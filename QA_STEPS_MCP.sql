 -- MCP Data Source Tests 1-9 --

 /* -------------------------------------------------------------------------------------
   CHECK 1 – Grain parity (whole data source)
   Expect: every *_old = *_new. Any diff = the edit changed row multiplication.
   ------------------------------------------------------------------------------------- */
SELECT      'old' AS version
            , COUNT(*)                            AS total_rows
            , COUNT(DISTINCT campaign_member_id)  AS members
            , COUNT(DISTINCT lead_or_contact_id)  AS people
            , COUNT(DISTINCT campaign_id)         AS campaigns
FROM        mcp_old
UNION ALL
SELECT      'new'
            , COUNT(*)
            , COUNT(DISTINCT campaign_member_id)
            , COUNT(DISTINCT lead_or_contact_id)
            , COUNT(DISTINCT campaign_id)
FROM        mcp_new
;


/* -------------------------------------------------------------------------------------
   CHECK 2 – Member-level exceptions
   Expect: 0 rows. Shows members missing from either side or with different fan-out.
   ------------------------------------------------------------------------------------- */
SELECT      campaign_member_id
            , tactic_name
            , rows_old
            , rows_new
            , CASE
                WHEN rows_old = 0 THEN 'only in new'
                WHEN rows_new = 0 THEN 'only in old'
                ELSE 'row count differs'
              END AS issue
FROM        mcp_compare
WHERE       rows_old <> rows_new
ORDER BY    issue
            , tactic_name
LIMIT       500
;


/* -------------------------------------------------------------------------------------
   CHECK 3 – Channel must ONLY move on Trial campaigns
   Expect: changed_members = 0 for every non-Trial tactic_type.
   ------------------------------------------------------------------------------------- */
SELECT      tactic_type
            , COUNT(*)                                                              AS members
            , COUNT_IF(EQUAL_NULL(tactic_source, attributed_tactic_source) = FALSE) AS changed_members
FROM        mcp_compare
GROUP BY    tactic_type
ORDER BY    changed_members DESC
;


/* -------------------------------------------------------------------------------------
   CHECK 4 – Migration matrix (old -> new channel), Trial campaigns
   Shows exactly where members moved. Use to explain dashboard shifts.
   ------------------------------------------------------------------------------------- */
SELECT      tactic_name
            , tactic_source               AS tactic_source_old
            , attributed_tactic_source    AS tactic_source_new
            , category_old
            , category_new
            , COUNT(*)                    AS members
            , RATIO_TO_REPORT(COUNT(*)) OVER (PARTITION BY tactic_name) AS pct_of_campaign
FROM        mcp_compare
WHERE       tactic_type = 'Trial'
GROUP BY    1, 2, 3, 4, 5
ORDER BY    tactic_name
            , members DESC
;


/* -------------------------------------------------------------------------------------
   CHECK 5 – Independent benchmark vs RAW campaign member table (PDRP)
   Model vs source system. Expect raw_members = model_members, except for
   members whose lead/contact isn't in DW.MARKETING_PEOPLE (inner join drops them;
   this happens in BOTH old and new, so it's existing behavior, not a regression).
   ------------------------------------------------------------------------------------- */
WITH raw AS (
    SELECT      cm.utm_source_flow_c AS utm_source
                , cm.utm_medium_flow_c AS utm_medium
                , COUNT(DISTINCT cm.id) AS raw_members
    FROM        PROD_ANALYTICS_DB.SALESFORCE.CAMPAIGN_MEMBER cm
    INNER JOIN  PROD_ANALYTICS_DB.SALESFORCE.CAMPAIGN c
                ON c.id = cm.campaign_id
    WHERE       NOT cm.is_deleted
                AND NOT c.is_deleted
                AND c.name ILIKE '%PDRP%'
    GROUP BY    1, 2
)
, model AS (
    SELECT      cm_utm_source AS utm_source
                , cm_utm_medium AS utm_medium
                , COUNT(*) AS model_members
    FROM        mcp_compare
    WHERE       tactic_name ILIKE '%PDRP%'
    GROUP BY    1, 2
)
SELECT      COALESCE(r.utm_source, m.utm_source) AS utm_source
            , COALESCE(r.utm_medium, m.utm_medium) AS utm_medium
            , COALESCE(r.raw_members, 0)   AS raw_members
            , COALESCE(m.model_members, 0) AS model_members
            , COALESCE(r.raw_members, 0) - COALESCE(m.model_members, 0) AS dropped_by_model
FROM        raw r
FULL OUTER JOIN model m
            ON  EQUAL_NULL(r.utm_source, m.utm_source)
            AND EQUAL_NULL(r.utm_medium, m.utm_medium)
ORDER BY    raw_members DESC
;


/* -------------------------------------------------------------------------------------
   CHECK 6 – Unmapped / fallback audit (Trial)
   Everything landing in 'Other' or with NULL medium. Decide if mapping needs new values.
   ------------------------------------------------------------------------------------- */
SELECT      attributed_tactic_source
            , LOWER(cm_utm_source) AS utm_source
            , LOWER(cm_utm_medium) AS utm_medium
            , COUNT(*)             AS members
FROM        mcp_compare
WHERE       tactic_type = 'Trial'
            AND (attributed_tactic_source = 'Other' OR cm_utm_medium IS NULL)
GROUP BY    1, 2, 3
ORDER BY    members DESC
;


/* -------------------------------------------------------------------------------------
   CHECK 7 – Funnel totals unchanged; only split moves (PDRP)
   Expect: SUM across categories identical old vs new for every metric.
   Mirrors Tableau COUNTD logic at person level.
   ------------------------------------------------------------------------------------- */
WITH base AS (
    SELECT      'old' AS version, category_old AS category, campaign_member_id, lead_or_contact_id, mql_date, flag_pql, sql_date_new
    FROM        mcp_compare
    WHERE       tactic_name ILIKE '%PDRP%'
    UNION ALL
    SELECT      'new', category_new, campaign_member_id, lead_or_contact_id, mql_date, flag_pql, sql_date_new
    FROM        mcp_compare
    WHERE       tactic_name ILIKE '%PDRP%'
)
SELECT      version
            , category
            , COUNT(DISTINCT campaign_member_id)                                             AS trials
            , COUNT(DISTINCT IFF(mql_date IS NOT NULL, lead_or_contact_id, NULL))            AS mqls
            , COUNT(DISTINCT IFF(flag_pql::VARCHAR IN ('1', 'true', 'TRUE'), lead_or_contact_id, NULL)) AS pqls
            , COUNT(DISTINCT IFF(sql_date_new IS NOT NULL, lead_or_contact_id, NULL))        AS sqls
FROM        base
GROUP BY    GROUPING SETS ((version, category), (version))   -- NULL category row = version total
ORDER BY    version
            , category NULLS LAST
;


/* -------------------------------------------------------------------------------------
   CHECK 8 – UTM_TERM change impact
   Rows where member-level term replaced the person-level term.
   ------------------------------------------------------------------------------------- */
SELECT      tactic_type
            , COUNT_IF(EQUAL_NULL(utm_term_old, utm_term_new))                          AS unchanged
            , COUNT_IF(utm_term_old IS NULL AND utm_term_new IS NOT NULL)               AS newly_populated
            , COUNT_IF(utm_term_old IS NOT NULL AND utm_term_new IS NOT NULL
                       AND utm_term_old <> utm_term_new)                                 AS overwritten
            , COUNT_IF(utm_term_old IS NOT NULL AND utm_term_new IS NULL)               AS lost   -- expect 0
FROM        mcp_compare
GROUP BY    tactic_type
ORDER BY    overwritten DESC
;


/* -------------------------------------------------------------------------------------
   CHECK 9 – Lead-level vs member-level disagreement (PDRP)
   Quantifies why the change matters: person-level LT medium vs member medium.
   ------------------------------------------------------------------------------------- */
SELECT      LOWER(cm.cm_utm_medium)                      AS member_medium
            , LOWER(mp.last_touch_utm_medium)            AS lead_last_touch_medium
            , COUNT(*)                                   AS members
FROM        mcp_compare cm
LEFT JOIN   PROD_ANALYTICS_DB.DW.MARKETING_PEOPLE mp
            ON mp.id = cm.lead_or_contact_id
WHERE       cm.tactic_name ILIKE '%PDRP%'
GROUP BY    1, 2
ORDER BY    members DESC
;
