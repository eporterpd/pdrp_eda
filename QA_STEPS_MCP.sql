/* =====================================================================================
   MCP data source – attribution change reconciliation (30NOV26)
   Compares ORIGINAL logic (DATA_SOURCE - MCP.sql) vs NEW logic
   (MCP_test_with_attribution_changes_24NOV26.sql).

   Expected outcomes
     - Row counts / member counts / funnel totals: IDENTICAL (change is 1:1 at member grain)
     - Only the channel split (tactic_source -> attributed_tactic_source) should move,
       and only for campaign type = 'Trial'
     - PDRP benchmark (Salesforce, 23NOV26): google/cpc 563, bing/cpc 12, bing/pmax 9,
       display 14, facebook/social 18, website/direct 3,816 (~4.6k members total)

   Run order: STEP 0 once per session, then any of checks 1–9.
   ===================================================================================== */


/* -------------------------------------------------------------------------------------
   STEP 0 – materialize both versions as session temp tables
   - Paste each full query body after "AS" (it starts with WITH ...).
   - REMOVE the [TEST FILTER 30NOV26] PDRP filter from the new query first, so both
     versions cover the same campaigns. Scope to PDRP later in the checks instead.
   ------------------------------------------------------------------------------------- */
CREATE OR REPLACE TEMPORARY TABLE mcp_old AS
/* <<< paste DATA_SOURCE - MCP copy_QA_Review_Edits.sql here (original logic + pd_account_leads tie-breaker only) >>> */
;

CREATE OR REPLACE TEMPORARY TABLE mcp_new AS
/* <<< paste new_revised_mcp_ds_with_attribution_QA_Review_Edits.sql here (test filter removed; includes affiliate mapping fix) >>> */
;

-- Member-grain comparison table. Every field used is 1:1 with campaign_member_id,
-- so ANY_VALUE / MAX are safe. Row counts per member capture fan-out (product interest, opps).
CREATE OR REPLACE TEMPORARY TABLE mcp_compare AS
WITH o AS (
    SELECT      campaign_member_id
                , ANY_VALUE(tactic_name)        AS tactic_name
                , ANY_VALUE(tactic_type)        AS tactic_type
                , ANY_VALUE(lead_or_contact_id) AS lead_or_contact_id
                , ANY_VALUE(tactic_source)      AS tactic_source
                , MAX(utm_term)                 AS utm_term_old
                , MAX(mql_date)                 AS mql_date
                , MAX(flag_pql)                 AS flag_pql
                , MAX(sql_date_new)             AS sql_date_new
                , COUNT(*)                      AS rows_old
    FROM        mcp_old
    GROUP BY    campaign_member_id
)
, n AS (
    SELECT      campaign_member_id
                , ANY_VALUE(attributed_tactic_source) AS attributed_tactic_source
                , ANY_VALUE(cm_utm_source)            AS cm_utm_source
                , ANY_VALUE(cm_utm_medium)            AS cm_utm_medium
                , ANY_VALUE(cm_utm_campaign)          AS cm_utm_campaign
                , MAX(utm_term)                       AS utm_term_new
                , COUNT(*)                            AS rows_new
    FROM        mcp_new
    GROUP BY    campaign_member_id
)
SELECT      COALESCE(o.campaign_member_id, n.campaign_member_id) AS campaign_member_id
            , o.tactic_name
            , o.tactic_type
            , o.lead_or_contact_id
            , o.tactic_source
            , n.attributed_tactic_source
            , n.cm_utm_source
            , n.cm_utm_medium
            , n.cm_utm_campaign
            , o.utm_term_old
            , n.utm_term_new
            , o.mql_date
            , o.flag_pql
            , o.sql_date_new
            , COALESCE(o.rows_old, 0) AS rows_old
            , COALESCE(n.rows_new, 0) AS rows_new
            -- mirrors Tableau [Campaign Source Category]
            , CASE o.tactic_source
                WHEN 'Email' THEN 'Email'                         WHEN 'Email - Nurture' THEN 'Email'
                WHEN 'Event - Community' THEN 'Events'            WHEN 'Event - Corporate Tradeshow' THEN 'Events'
                WHEN 'Event - Executive Briefing' THEN 'Events'   WHEN 'Event - PD Hosted' THEN 'Events'
                WHEN 'Event - PD Hosted Boutique Events' THEN 'Events'
                WHEN 'Event - PD Led' THEN 'Events'               WHEN 'Event - Regional Tradeshow' THEN 'Events'
                WHEN 'Event - Summit' THEN 'Events'               WHEN 'Event - Tradeshow' THEN 'Events'
                WHEN 'Affiliate' THEN 'Performance Marketing'     WHEN 'Commission/Conversion Based' THEN 'Performance Marketing'
                WHEN 'Content Syndication' THEN 'Performance Marketing'
                WHEN 'DiscoveryAds' THEN 'Performance Marketing'  WHEN 'Display Ad' THEN 'Performance Marketing'
                WHEN 'Offsite Promotion' THEN 'Performance Marketing'
                WHEN 'Review & Industry Sites' THEN 'Performance Marketing'
                WHEN 'Search - Paid' THEN 'Performance Marketing' WHEN 'Social - Paid' THEN 'Performance Marketing'
                WHEN 'Search - Organic' THEN 'Search - Organic'   WHEN 'Web Direct' THEN 'Web Direct'
                ELSE 'Other'
              END AS category_old
            , CASE n.attributed_tactic_source
                WHEN 'Email' THEN 'Email'                         WHEN 'Email - Nurture' THEN 'Email'
                WHEN 'Event - Community' THEN 'Events'            WHEN 'Event - Corporate Tradeshow' THEN 'Events'
                WHEN 'Event - Executive Briefing' THEN 'Events'   WHEN 'Event - PD Hosted' THEN 'Events'
                WHEN 'Event - PD Hosted Boutique Events' THEN 'Events'
                WHEN 'Event - PD Led' THEN 'Events'               WHEN 'Event - Regional Tradeshow' THEN 'Events'
                WHEN 'Event - Summit' THEN 'Events'               WHEN 'Event - Tradeshow' THEN 'Events'
                WHEN 'Affiliate' THEN 'Performance Marketing'     WHEN 'Commission/Conversion Based' THEN 'Performance Marketing'
                WHEN 'Content Syndication' THEN 'Performance Marketing'
                WHEN 'DiscoveryAds' THEN 'Performance Marketing'  WHEN 'Display Ad' THEN 'Performance Marketing'
                WHEN 'Offsite Promotion' THEN 'Performance Marketing'
                WHEN 'Review & Industry Sites' THEN 'Performance Marketing'
                WHEN 'Search - Paid' THEN 'Performance Marketing' WHEN 'Social - Paid' THEN 'Performance Marketing'
                WHEN 'Search - Organic' THEN 'Search - Organic'   WHEN 'Web Direct' THEN 'Web Direct'
                ELSE 'Other'
              END AS category_new
FROM        o
FULL OUTER JOIN n
            ON o.campaign_member_id = n.campaign_member_id
;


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
   CHECK 2B – [QA_Review_Edits] Fan-out driver for the CHECK 2 exceptions
   Side-by-side old vs new, per exception member: which multiplying dimension differs?
   Row count = product_interest x opps x mql events (cross-product), so the column whose
   old/new distinct count differs is the dimension that changed between builds.
   Interpretation: all *_diff = 0 yet rows differ -> duplicate rows inside one dimension (see 2C).
   ------------------------------------------------------------------------------------- */
WITH ex AS (
    SELECT      campaign_member_id
    FROM        mcp_compare
    WHERE       rows_old <> rows_new
)
, o AS (
    SELECT      campaign_member_id
                , COUNT(*)                                 AS rows_old
                , COUNT(DISTINCT product_interest)         AS prod_interest_old
                , COUNT(DISTINCT sql_opp_id)               AS sql_opps_old
                , COUNT(DISTINCT opportunity_created_date) AS sal_opps_old
                , COUNT(DISTINCT every_mql_reached)        AS mql_events_old
    FROM        mcp_old
    WHERE       campaign_member_id IN (SELECT campaign_member_id FROM ex)
    GROUP BY    campaign_member_id
)
, n AS (
    SELECT      campaign_member_id
                , COUNT(*)                                 AS rows_new
                , COUNT(DISTINCT product_interest)         AS prod_interest_new
                , COUNT(DISTINCT sql_opp_id)               AS sql_opps_new
                , COUNT(DISTINCT opportunity_created_date) AS sal_opps_new
                , COUNT(DISTINCT every_mql_reached)        AS mql_events_new
    FROM        mcp_new
    WHERE       campaign_member_id IN (SELECT campaign_member_id FROM ex)
    GROUP BY    campaign_member_id
)
SELECT      ex.campaign_member_id
            , c.tactic_name
            , c.tactic_type
            , COALESCE(o.rows_old, 0)                                          AS rows_old
            , COALESCE(n.rows_new, 0)                                          AS rows_new
            , COALESCE(n.prod_interest_new, 0) - COALESCE(o.prod_interest_old, 0) AS prod_interest_diff
            , COALESCE(n.sql_opps_new, 0)      - COALESCE(o.sql_opps_old, 0)      AS sql_opps_diff
            , COALESCE(n.sal_opps_new, 0)      - COALESCE(o.sal_opps_old, 0)      AS sal_opps_diff
            , COALESCE(n.mql_events_new, 0)    - COALESCE(o.mql_events_old, 0)    AS mql_events_diff
FROM        ex
LEFT JOIN   o ON o.campaign_member_id = ex.campaign_member_id
LEFT JOIN   n ON n.campaign_member_id = ex.campaign_member_id
LEFT JOIN   mcp_compare c ON c.campaign_member_id = ex.campaign_member_id
ORDER BY    tactic_name
            , ex.campaign_member_id
;


/* -------------------------------------------------------------------------------------
   CHECK 2C – [QA_Review_Edits] Upstream duplicate-key tests (fan-out sources in the model)
   Expect: dup_keys = 0 for each. Any > 0 is a candidate for the row-count drift.
   Run twice a few minutes apart; if counts move, the source is mid-refresh / non-deterministic.
   ------------------------------------------------------------------------------------- */
SELECT      'MARKETING_PEOPLE.id'                                   AS source_key
            , COUNT(*) - COUNT(DISTINCT id)                         AS dup_keys
FROM        PROD_ANALYTICS_DB.DW.MARKETING_PEOPLE
UNION ALL
SELECT      'CAMPAIGN_MEMBER_PRODUCT_INTEREST (campaign_member_id, interest)'
            , COUNT(*) - COUNT(DISTINCT campaign_member_id || '|' || COALESCE(interest, ''))
FROM        PROD_ANALYTICS_DB.DW.CAMPAIGN_MEMBER_PRODUCT_INTEREST
UNION ALL
SELECT      'CAMPAIGN.id (not deleted, non-operational)'
            , COUNT(*) - COUNT(DISTINCT id)
FROM        PROD_ANALYTICS_DB.SALESFORCE.CAMPAIGN
WHERE       NOT is_deleted
            AND NOT type ILIKE 'operational'
;


/* -------------------------------------------------------------------------------------
   CHECK 2D – [QA_Review_Edits] Are the MARKETING_PEOPLE duplicates for the CHECK 2 exception
   members exact copies or different versions?
   The data source ends in SELECT DISTINCT, which collapses exact duplicates but NOT rows that
   differ in any selected column.
   distinct_versions = 1 for all -> exact dups, collapsed by DISTINCT, NOT the cause of check 2.
   distinct_versions > 1         -> dup rows differ between loads; DISTINCT can't collapse them,
                                    which would produce the 2x / 0.5x row swings seen in check 2.
   ------------------------------------------------------------------------------------- */
SELECT      mp.id
            , COUNT(*)                    AS mp_rows
            , COUNT(DISTINCT HASH(mp.*))  AS distinct_versions
            , MIN(mp.etl_created)         AS first_etl
            , MAX(mp.etl_created)         AS last_etl
FROM        PROD_ANALYTICS_DB.DW.MARKETING_PEOPLE mp
WHERE       mp.id IN (
                SELECT  lead_or_contact_id
                FROM    mcp_compare
                WHERE   rows_old <> rows_new
            )
GROUP BY    mp.id
ORDER BY    distinct_versions DESC
            , mp_rows DESC
;


/* -------------------------------------------------------------------------------------
   CHECK 2E – [QA_Review_Edits] Which output columns vary WITHIN a member, per build?
   Lists every column with >1 distinct value across the member's rows. Those columns are what
   keeps SELECT DISTINCT from collapsing the rows. Compare old vs new: a column that varies in
   one build only is the driver of the row-count difference.
   Swap in any campaign_member_id from CHECK 2 (one 4->2 case and one 1->2 case are preloaded).
   ------------------------------------------------------------------------------------- */
WITH r AS (
    SELECT      'old'                          AS version
                , campaign_member_id
                , OBJECT_CONSTRUCT_KEEP_NULL(*) AS obj
    FROM        mcp_old
    WHERE       campaign_member_id IN ('00v4400001NTImpAAH', '00v4400001PCHrAAAX')
    UNION ALL
    SELECT      'new'
                , campaign_member_id
                , OBJECT_CONSTRUCT_KEEP_NULL(*)
    FROM        mcp_new
    WHERE       campaign_member_id IN ('00v4400001NTImpAAH', '00v4400001PCHrAAAX')
)
SELECT      r.campaign_member_id
            , r.version
            , f.key                                  AS varying_column
            , COUNT(DISTINCT f.value::VARCHAR)       AS distinct_values
FROM        r
, LATERAL   FLATTEN(input => r.obj) f
GROUP BY    r.campaign_member_id
            , r.version
            , f.key
HAVING      COUNT(DISTINCT f.value::VARCHAR) > 1
ORDER BY    r.campaign_member_id
            , f.key
            , r.version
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
   CHECK 5B – [QA_Review_Edits] Why does the model drop PDRP members that exist in raw?
   Classifies every raw PDRP member missing from mcp_compare.
   Model-side exclusions: person not in MARKETING_PEOPLE (inner join), campaign type 'operational'.
   Expect: total across rows = DROPPED_BY_MODEL total in CHECK 5 (94 on last run).
   ------------------------------------------------------------------------------------- */
SELECT      cm.utm_source_flow_c                          AS utm_source
            , cm.utm_medium_flow_c                        AS utm_medium
            , c.type                                      AS campaign_type
            , IFF(mp.id IS NULL
                  , 'not in MARKETING_PEOPLE'
                  , 'in MARKETING_PEOPLE')                AS mp_status
            , COUNT(DISTINCT cm.id)                       AS dropped_members
FROM        PROD_ANALYTICS_DB.SALESFORCE.CAMPAIGN_MEMBER cm
INNER JOIN  PROD_ANALYTICS_DB.SALESFORCE.CAMPAIGN c
            ON c.id = cm.campaign_id
LEFT JOIN   mcp_compare m
            ON m.campaign_member_id = cm.id
LEFT JOIN   (
                SELECT DISTINCT id
                FROM   PROD_ANALYTICS_DB.DW.MARKETING_PEOPLE
            ) mp
            ON mp.id = cm.lead_or_contact_id
WHERE       NOT cm.is_deleted
            AND NOT c.is_deleted
            AND c.name ILIKE '%PDRP%'
            AND m.campaign_member_id IS NULL
GROUP BY    1, 2, 3, 4
ORDER BY    dropped_members DESC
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
-- [QA_Review_Edits] MARKETING_PEOPLE is not unique on id, so the original LEFT JOIN fanned out
-- (11,682 rows vs 5,186 PDRP members). Pre-aggregate to one row per id (MAX = deterministic).
-- members must now equal the PDRP model count in CHECK 5 / CHECK 7 (trials).
SELECT      LOWER(cm.cm_utm_medium)                      AS member_medium
            , LOWER(mp.last_touch_utm_medium)            AS lead_last_touch_medium
            , COUNT(DISTINCT cm.campaign_member_id)      AS members
FROM        mcp_compare cm
LEFT JOIN   (
                SELECT      id
                            , MAX(last_touch_utm_medium) AS last_touch_utm_medium
                FROM        PROD_ANALYTICS_DB.DW.MARKETING_PEOPLE
                GROUP BY    id
            ) mp
            ON mp.id = cm.lead_or_contact_id
WHERE       cm.tactic_name ILIKE '%PDRP%'
GROUP BY    1, 2
ORDER BY    members DESC
;

/* CHECK 9B – [QA_Review_Edits] Confirms the check 9 fan-out source and the reconcile total.
   Expect: dup_ids = 0 ideally; if > 0, MARKETING_PEOPLE has multiple rows per id.
   reconciled_members must equal PDRP members in CHECK 7 (new / total row, trials). */
-- [v2] COUNT(*) - COUNT(DISTINCT id) also counts NULL-id rows. Split NULLs from true duplicates.
SELECT      COUNT(*)                                    AS total_rows
            , COUNT(*) - COUNT(id)                      AS null_id_rows
            , COUNT(DISTINCT id)                        AS distinct_ids
            , COUNT(id) - COUNT(DISTINCT id)            AS true_dup_rows
            , (SELECT COUNT(*) FROM mcp_compare WHERE tactic_name ILIKE '%PDRP%') AS pdrp_members_model
FROM        PROD_ANALYTICS_DB.DW.MARKETING_PEOPLE
;

/* CHECK 9C – [QA_Review_Edits] Rows-per-id profile for the PDRP members only.
   Expect: every id has 1 row. Anything else is the fan-out source in check 9. */
SELECT      rows_per_id
            , COUNT(*) AS ids
FROM        (
                SELECT      mp.id
                            , COUNT(*) AS rows_per_id
                FROM        PROD_ANALYTICS_DB.DW.MARKETING_PEOPLE mp
                WHERE       mp.id IN (
                                SELECT lead_or_contact_id
                                FROM   mcp_compare
                                WHERE  tactic_name ILIKE '%PDRP%'
                            )
                GROUP BY    mp.id
            )
GROUP BY    rows_per_id
ORDER BY    rows_per_id
;

/* CHECK 9D – [QA_Review_Edits] Inspect a few duplicated PDRP ids to see which columns differ. */
SELECT      mp.*
FROM        PROD_ANALYTICS_DB.DW.MARKETING_PEOPLE mp
WHERE       mp.id IN (
                SELECT      id
                FROM        PROD_ANALYTICS_DB.DW.MARKETING_PEOPLE
                WHERE       id IN (SELECT lead_or_contact_id FROM mcp_compare WHERE tactic_name ILIKE '%PDRP%')
                GROUP BY    id
                HAVING      COUNT(*) > 1
                LIMIT       3
            )
ORDER BY    mp.id
;
