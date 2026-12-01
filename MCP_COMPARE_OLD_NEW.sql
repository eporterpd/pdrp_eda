-- 0 - Member-grain comparison table. Every field used is 1:1 with campaign_member_id,
-- so ANY_VALUE / MAX are safe. Row counts per member capture fan-out (product interest, opps).
CREATE OR REPLACE TEMPORARY TABLE STG_ANALYTICS_DB.MARKETING_TMP.MCP_COMPARE AS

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
