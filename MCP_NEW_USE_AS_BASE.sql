-- 0 CREATE TEMP MCP_NEW TABLE --

CREATE OR REPLACE TEMPORARY TABLE STG_ANALYTICS_DB.MARKETING_TMP.MCP_NEW AS

-- mcp new (edit) -- [24NOV26] campaign-member UTM attribution added; search tag [ATTRIBUTION 24NOV26]
-- ADDED REVISIONS TO ATTRIBUTED_TACTIC_SOURCE CASE STATEMENT TO INCLUDE AFFILIATE MEDIUMS AND SOCIAL PAID SOURCES. SEARCH TAG [QA_Review_Edits] -- 24NOV26


WITH leads_contacts_accounts AS (
    SELECT      id
                , lean_data_reporting_matched_account_c as account_id
    FROM        PROD_ANALYTICS_DB.SALESFORCE.LEAD
                WHERE NOT is_deleted
    UNION
    SELECT      id
                , account_id
    FROM        PROD_ANALYTICS_DB.SALESFORCE.CONTACT
                WHERE NOT is_deleted
)

, customers as (
    SELECT      c.CUSTOMER_ID
                , pdd.sfdc_account_c sfdc_account__c
                -- return the first active state date within the hierarchy of customer subsidiary accounts
                , first_value(first_active_state_date) OVER (
                    PARTITION BY c.CUSTOMER_ID
                    ORDER BY a.first_active_state_date
                    ROWS BETWEEN UNBOUNDED PRECEDING AND UNBOUNDED FOLLOWING
                ) AS customer_since
    FROM        PROD_ANALYTICS_DB.DW.ACCOUNT_D a
    INNER JOIN  PROD_ANALYTICS_DB.DW.CUSTOMER_D c USING (CUSTOMER_ID)
    INNER JOIN  PROD_ANALYTICS_DB.SALESFORCE.PD_DATA_C pdd ON pdd.pd_account_id_c = a.pd_account_id
    WHERE       a.etl_valid_now = 1
                AND a.state_end > GETDATE()
                AND NOT pdd.is_deleted
)

, campaign_member_new_logo_or_expansion AS (
    SELECT  DISTINCT cm.id AS campaign_member_id,
            c2.CUSTOMER_ID AS CUSTOMER_ID,
            c2.customer_since AS customer_since,
            -- if someone responded to a campaign after they became a customer, classify that
            -- campaign response as Expansion, otherwise mark it as New Logo
            CASE
              WHEN c2.customer_since::date <= cm.created_date::date THEN 'Expansion'
              ELSE 'New Logo'
              END AS new_logo_or_expansion
    FROM    PROD_ANALYTICS_DB.SALESFORCE.CAMPAIGN_MEMBER cm
            LEFT JOIN leads_contacts_accounts lca on lca.id = cm.lead_or_contact_id
            LEFT JOIN PROD_ANALYTICS_DB.SALESFORCE.ACCOUNT a on a.id = lca.account_id
            LEFT JOIN customers c2 on c2.sfdc_account__c = a.id
          where
            --cm.has_responded
            not cm.is_deleted
            -- a.is_deleted can be False or null because
            -- not every Campaign Member will have a related
            -- Salesforce Account. For instance, Lead records
            -- can sometimes have a matched Account
            -- ( lean_data_reporting_matched_account_c ) but this
            -- will not always be the case.
            and (not a.is_deleted or a.is_deleted is null)
)
//
, campaign_members AS (
    SELECT      cm.id AS campaign_member_id
                , campaign_id AS campaign_id
                , cm.first_responded_date
                , cm. created_date
                , campaign_member_new_logo_or_expansion.customer_since
                , campaign_member_new_logo_or_expansion.CUSTOMER_ID
                , has_responded AS campaign_member_has_responded
                , cm.status AS campaign_member_status
                , cm.lead_or_contact_id
                , row_number() over (partition by cm.lead_or_contact_id order by cm.created_date) campaign_member_ft_lt
                // we use COALESCE to prevent - in rare circumstances - Null values from being returned
                , COALESCE(campaign_member_new_logo_or_expansion.new_logo_or_expansion, 'New Logo') AS new_logo_or_expansion
                , case when sl.id is not null then sl.engagio_engagement_minutes_last_3_months_c when sc.id is not null then sc.engagio_engagement_minutes_last_3_months_c else null end as demandbase_engagement_minutes_three_mnth
                , case when sl.id is not null then sl.engagio_engagement_minutes_last_7_days_c when sc.id is not null then sc.engagio_engagement_minutes_last_7_days_c else null end as demandbase_engagement_minutes_seven_days
                , case when sl.id is not null then sl.lead_score_demographic_c when sc.id is not null then sc.lead_score_demographic_c else null end as lead_score_demographic
                , case when sl.id is not null then sl.lead_score_behavioral_c when sc.id is not null then sc.lead_score_behavioral_c else null end as lead_score_behavioral
                , case when sl.id is not null then sl.lead_score_total_c when sc.id is not null then sc.lead_score_total_c else null end as lead_score_total
                -- [ATTRIBUTION 24NOV26] member-level UTMs captured at time of campaign membership (e.g. trial sign-up)
                , cm.utm_source_flow_c   AS cm_utm_source
                , cm.utm_medium_flow_c   AS cm_utm_medium
                , cm.utm_campaign_flow_c AS cm_utm_campaign
                , cm.utm_content_flow_c  AS cm_utm_content
                , cm.utm_term_flow_c     AS cm_utm_term
    FROM        PROD_ANALYTICS_DB.SALESFORCE.CAMPAIGN_MEMBER cm
    LEFT JOIN   campaign_member_new_logo_or_expansion ON campaign_member_new_logo_or_expansion.campaign_member_id = cm.id
    LEFT JOIN   PROD_ANALYTICS_DB.SALESFORCE.LEAD sl on cm.lead_or_contact_id=sl.id
    LEFT JOIN   PROD_ANALYTICS_DB.SALESFORCE.CONTACT sc on cm.lead_or_contact_id=sc.id
    WHERE       NOT cm.is_deleted
  
)


, sal_and_sql AS (
    SELECT DISTINCT     
        mp.id AS marketing_people_id,
        mp.mql_date,
        opp.created_date AS opportunity_created_date,
        DATEDIFF('day', mql_date, TO_DATE(opp.created_date)) AS days_mql_to_ocr,
        ocr.created_date AS opp_contact_role_created,
        opp.stage_name,
        opp.prior_stage_c AS prior_stage,
        1 AS is_sal, -- all rows returned are Sales Accepted Leads
        CASE WHEN opp.stage_name NOT LIKE '00%' THEN 1 ELSE 0 END AS is_sql
      --   opp.owner_id AS sal_sql_opportunity_owner_id, -- ensure this exists or replace with correct field
     --    opp_owner.name AS sal_sql_opportunity_owner -- new field
    FROM PROD_ANALYTICS_DB.DW.MARKETING_PEOPLE mp
    INNER JOIN PROD_ANALYTICS_DB.SALESFORCE.OPPORTUNITY_CONTACT_ROLE ocr ON ocr.contact_id = mp.id
    INNER JOIN PROD_ANALYTICS_DB.SALESFORCE.OPPORTUNITY opp ON opp.id = ocr.opportunity_id
   -- LEFT JOIN "PROD_ANALYTICS_DB"."BI_ANALYTICS"."SALESFORCE_USER" opp_owner ON opp.owner_id = opp_owner.id -- join to get owner name
    WHERE mql_date IS NOT NULL
        AND DATEDIFF('day', mql_date, TO_DATE(opp.created_date)) < 61
        AND DATEDIFF('day', mql_date, TO_DATE(opp.close_date)) >= 0
)

, openopps as
(
select id as opp_id, account_id, stage_name, created_date
from PROD_ANALYTICS_DB.SALESFORCE.OPPORTUNITY
where is_deleted=FALSE
and stage_name NOT LIKE '00%'
and stage_name NOT LIKE '07%'
and stage_name NOT LIKE '08%'
and type NOT IN ('Partner Sponsorship', 'Organic Growth', 'M2M Organic Growth', 'Admin','Renewal')
)

, pd_account_leads as
(
select pal.person_id, pal.pd_account_id_c, flag_pql from
(
select 
        pdd.pd_account_id_c 
      , pdd.created_date as first_contact_created_date
      , coalesce(pdd.parent_lead_c, pddc.contact_name_c) AS person_id
      from PROD_ANALYTICS_DB.SALESFORCE.PD_DATA_C pdd       
      left join PROD_ANALYTICS_DB.SALESFORCE.PD_DATA_CONTACT_C pddc on pdd.id = pddc.pd_data_c
      -- keep first contact created only
      qualify row_number() over (partition by pdd.pd_account_id_c order by pddc.created_date asc) = 1
) pal
LEFT JOIN   "PROD_ANALYTICS_DB"."BI_ANALYTICS"."PRODUCT_INTELLIGENCE_TRIAL_ENGAGEMENT" trial_engage on pal.pd_account_id_c = trial_engage.pd_account_id 
-- unable to swap over -- ep --
),
sql_new as
(
SELECT DISTINCT mp.id
                , mp.email
                , mp.lead_status
                , mp.mql_date
                , opp.id as opp_id
                , to_date(ocr.created_date) oppcr_created_date
                , opp.name
                , opp.stage_name
                ,opp.type
               --  , opp.owner_id AS sql_opportunity_owner_id -- new field
                -- , opp_owner.name AS sql_opportunity_owner -- new field
                -- , TO_DATE(MIN(ocr.created_date)) earliest_opp_contact_role_created_date
                -- , TO_DATE(MAX(ocr.created_date)) most_recent_opp_contact_role_created_date
FROM PROD_ANALYTICS_DB.DW.MARKETING_PEOPLE mp
INNER JOIN PROD_ANALYTICS_DB.SALESFORCE.OPPORTUNITY_CONTACT_ROLE ocr ON ocr.contact_id = mp.id
INNER JOIN PROD_ANALYTICS_DB.SALESFORCE.OPPORTUNITY opp ON opp.id = ocr.opportunity_id
-- LEFT JOIN "PROD_ANALYTICS_DB"."BI_ANALYTICS"."SALESFORCE_USER" opp_owner ON opp.owner_id = opp_owner.id -- new field
WHERE opp.stage_name NOT LIKE '00%'
        AND ocr.created_date >= '2022-02-01'  --keep this window when running, considers all opportunities contact roles created after 2022-02-01 to determine the first sql date
        AND mp.SHOULD_NOT_SYNC_TO_MARKETO_C = false
--and mp.id='0034W00002vrfbLQAQ'
and (lead_status not in ('Duplicate') and lead_status is not null)
and ocr.created_date>=mql_date
and opp.is_deleted = false
and opp.TYPE NOT IN ('Partner Sponsorship', 'Organic Growth', 'M2M Organic Growth', 'Admin', 'Renewal') 
AND opp.ARR_UPSELL_AMOUNT_FS_C > 0  
AND (opp.PRIMARY_LOST_REASON_C NOT IN ('Clean Up', 'Cleanup') OR opp.PRIMARY_LOST_REASON_C IS NULL)
and ocr.created_date<=opp.close_date
order by 1,2,3,4,5,6
),
every_mql as
(
select distinct id, cast(mql_reached as date) mql_reached,'TRUE' as is_mql_new  
from PROD_ANALYTICS_DB.MARKETING.MQL_HISTORY
),

Marketing_whitelist as -- this should be moved to marketing people

(Select 
id as Lead_or_contact_ID,
Marketing_Whitelist_c,
from PROD_ANALYTICS_DB.SALESFORCE.LEAD
union 
Select 
id as Lead_or_contact_ID,
Marketing_Whitelist_c,
from PROD_ANALYTICS_DB.SALESFORCE.CONTACT
),
parent_campaigns AS (
SELECT 
    c1.id AS tactic_id,
    c1.parent_id,
    c2.parent_id AS top_parent_id,
    c1.name AS campaign_name,
    c1.type AS tactic_type,  -- Add child type
    CASE 
        WHEN LOWER(c2.name) ilike '%parent%' AND LOWER(c2.name) NOT ilike '%topparent%' THEN c2.name
        ELSE null
    END AS parent_campaign_name,
    c2.type AS parent_campaign_type,  -- Added parent type
    CASE
        WHEN LOWER(c3.name) ilike '%topparent%' THEN c3.name
        WHEN LOWER(c2.name) ilike '%topparent%' THEN c2.name 
        ELSE null
    END AS top_parent_campaign_name,
    CASE
        WHEN LOWER(c3.name) ilike '%topparent%' THEN c3.type
        WHEN LOWER(c2.name) ilike '%topparent%' THEN c2.type
        ELSE null
    END AS top_parent_campaign_type  -- Added top parent type
FROM PROD_ANALYTICS_DB.SALESFORCE.CAMPAIGN c1
LEFT JOIN PROD_ANALYTICS_DB.SALESFORCE.CAMPAIGN c2 
    ON c1.parent_id = c2.id
LEFT JOIN PROD_ANALYTICS_DB.SALESFORCE.CAMPAIGN c3
    ON c2.parent_id = c3.id

)

/*
This will return all combinations of campaign member, people and opportunities to enable
counting campaign responses over time, attributed opportunity value by campaign, and more, 
all from this one view.

Accordingly, duplicate rows are purposefully returned for leads, contacts, opportunities,
campaigns, campaign members and campaign member product interest.
*/
SELECT      DISTINCT
            marketing_people.id lead_or_contact_id
            , marketing_people.salesforce_account_id
            , marketing_people.revenue_segment
            , case when marketing_people.region='Unknown' and campaigns.type='Trial' and trial_engage.CREATION_IP_CONTINENT_CODE='NA' then 'NAM' 
                   when marketing_people.region='Unknown' and campaigns.type='Trial' and trial_engage.CREATION_IP_CONTINENT_CODE='EU' then 'EMEA'
                   when marketing_people.region='Unknown' and campaigns.type='Trial' and trial_engage.CREATION_IP_CONTINENT_CODE='AF' then 'EMEA' 
                   when marketing_people.region='Unknown' and campaigns.type='Trial' and trial_engage.CREATION_IP_CONTINENT_CODE='SA' then 'LATAM'
                   when marketing_people.region='Unknown' and campaigns.type='Trial' and trial_engage.CREATION_IP_CONTINENT_CODE='AS' then 'APJ'   
                   when marketing_people.region='Unknown' and campaigns.type='Trial' and trial_engage.CREATION_IP_CONTINENT_CODE='OC' then 'APJ'   
                   else marketing_people.region end as region
            
            
            ,  marketing_people.sales_segment AS sales_theater 
            
            , case when marketing_people.country is null and campaigns.type='Trial' then trial_engage.CREATION_IP_COUNTRY else marketing_people.country end as country
            , marketing_people.state
            , marketing_people.pd_summit_promo_code
            , marketing_people.lead_or_account_owner
            , usr.role as lead_or_account_owner_role
            , marketing_people.lead_or_account_owner_team
            , marketing_people.lead_or_account_owner_is_active
            , marketing_people.account_owner_is_active
            , marketing_people.email
            , marketing_people.is_free_email
            , marketing_people.title
            , case 
                when INITCAP(marketing_people.job_level__c) in ('Director','C-Level', 'Manager', 'Staff') then INITCAP(marketing_people.job_level__c)
                when INITCAP(marketing_people.job_level__c) = 'Vp' then 'VP' 
                when marketing_people.job_level__c = '部長クラス' then 'Director'
                when marketing_people.job_level__c = '役員クラス' then 'VP'
                when marketing_people.job_level__c = '経営者' then 'C-Level'
                when marketing_people.job_level__c = '課長クラス以上' then 'Manager'
                when marketing_people.job_level__c = '一般社員' then 'Staff'
                else 'Other' 
                end
             as job_level__c 
            , marketing_people.persona
            ,marketing_people.ACCOUNT_OWNER_NAME
            , marketing_people.account_name
            , marketing_people.name
            , marketing_people.lead_status
            , marketing_people.LEAD_LIFECYCLE_STAGE__C
            , marketing_people.created_date
            , marketing_people.mql_date
            , marketing_people.last_mql_date
            , marketing_people.is_mql
            , marketing_people.inquiry_date
            , marketing_people.is_sql as sql_c -- added field as required on BI-4661, data will only be populated from 4/4/2023 as evident in comments in ticket DATA-6398
            , marketing_people.sql_reached_c -- added field as required on BI-4661, data will only be populated from 4/4/2023 as evident in comments in ticket DATA-6398
            , marketing_people.last_sql_c -- added field as required on BI-4661, data will only be populated from 4/4/2023 as evident in comments in ticket DATA-6398
            , marketing_people.last_sql_reached_c -- added field as required on BI-4661, data will only be populated from 4/4/2023 as evident in comments in ticket DATA-6398
            , marketing_people.gclid__c
            , marketing_people.rundeck_oss_identified_date_c
            , marketing_people.ACCOUNT_OWNER_USER_TEAM AS account_user_team
            , marketing_people.IS_PUBLIC_SECTOR_ACCOUNT
            , salesforce_account.billing_country AS account_billing_country
            , coalesce(salesforce_account.is_greenfield_c, True) AS is_greenfield
            -- [ATTRIBUTION 24NOV26] prefer member-level UTM term; fall back to person-level last/first touch
            , COALESCE(campaign_members.cm_utm_term
                       , marketing_people.LAST_TOUCH_UTM_TERM
                       , marketing_people.FIRST_TOUCH_UTM_TERM) AS utm_term
            , campaigns.id AS campaign_id
            , campaigns.business_units_c AS campaign_business_unit
            , campaign_source_c AS campaign_source
            , campaign_source_c AS tactic_source
            , campaigns.pd_campaign_c AS pd_campaign_c
            , campaigns.source_type_c AS campaign_source_type
            , campaigns.source_type_c AS tactic_source_type
            , campaigns.event_type_c AS event_type
            , campaigns.marketing_program_c 
            , campaigns.marketing_vendor_c
            , campaigns.name AS campaign_name
            , campaigns.name AS tactic_name
            , campaigns.resource_name_c AS resource_name
            , campaigns.status AS campaign_status
            , campaigns.status AS tactic_status
            , campaigns.sub_program_c AS campaign_sub_program
            , campaigns.sub_program_c AS tactic_sub_program
            , campaigns.subtype_c AS campaign_subtype
            , campaigns.subtype_c AS tactic_subtype
            , campaigns.technology_partner_c AS campaign_technology_partner
            , campaigns.technology_partner_c AS tactic_technology_partner
            , campaigns.theme_c AS campaign_theme
            , campaigns.type AS campaign_type
            , campaigns.type AS tactic_type
            -- [ATTRIBUTION 24NOV26] member-level UTMs + member-level channel for Trial campaigns
            -- tactic_source / campaign_source left unchanged for backward compatibility
            , campaign_members.cm_utm_source
            , campaign_members.cm_utm_medium
            , campaign_members.cm_utm_campaign
            , campaign_members.cm_utm_content
            , CASE
                WHEN campaigns.type = 'Trial' AND campaign_members.cm_utm_medium IS NOT NULL THEN
                    CASE
                        WHEN LOWER(campaign_members.cm_utm_medium) IN ('cpc', 'ppc', 'pmax', 'paidsearch') THEN 'Search - Paid'
                        WHEN LOWER(campaign_members.cm_utm_medium) IN ('paidsocial', 'paid_social')
                          OR (LOWER(campaign_members.cm_utm_medium) = 'social'
                              AND LOWER(campaign_members.cm_utm_source) IN ('facebook', 'linkedin', 'reddit')) THEN 'Social - Paid' -- TODO: confirm facebook/social = paid
                        WHEN LOWER(campaign_members.cm_utm_medium) = 'display'   THEN 'Display Ad'
                        WHEN LOWER(campaign_members.cm_utm_medium) = 'email'     THEN 'Email'
                        WHEN LOWER(campaign_members.cm_utm_medium) = 'orgsocial' THEN 'Social - Organic'
                        -- [QA_Review_Edits] affiliate medium previously rolled up as Review & Industry Sites (Performance Marketing); avoid regression to 'Other'
                        WHEN LOWER(campaign_members.cm_utm_medium) = 'affiliate'
                         AND LOWER(campaign_members.cm_utm_source) IN ('gartner', 'stackshare', 'trustradius') THEN 'Review & Industry Sites'
                        WHEN LOWER(campaign_members.cm_utm_medium) = 'affiliate' THEN 'Affiliate'
                        WHEN LOWER(campaign_members.cm_utm_medium) IN ('direct', 'butterbar') THEN 'Web Direct'
                        ELSE 'Other'
                    END
                ELSE campaigns.campaign_source_c
              END AS attributed_tactic_source
            , campaigns.program_c as campaign_program -- removed old program field and replaced here as it was all null campaigns.campaign_program_c -- tickeet BI-4545
            , CAST(COALESCE(campaigns.budgeted_cost, 0) AS INT) AS budgeted_cost
            , campaign_members.created_date AS campaign_member_created_date
            , campaign_members.campaign_member_ft_lt
            , campaign_members.campaign_member_id
            , campaign_members.first_responded_date
            , campaign_members.campaign_member_has_responded
            , campaign_members.campaign_member_status
            , campaign_members.new_logo_or_expansion
            , campaign_members.customer_since
            , campaign_members.CUSTOMER_ID
            , campaigns.start_date AS campaign_start_date
            , campaigns.start_date AS tactic_start_date
            , campaigns.end_date AS tactic_end_date
            , campaigns.campaign_owner_name
            , campaigns.campaign_owner_name as tactic_owner_name
            , parent_campaigns.parent_campaign_name
            , parent_campaigns.parent_campaign_type  -- Added parent campaign type
            , parent_campaigns.top_parent_campaign_name
            , parent_campaigns.top_parent_campaign_type  -- Added top parent campaign type
            , IFNULL(sal_and_sql.is_sal, FALSE) AS is_sal
            , IFNULL(sal_and_sql.is_sql, FALSE) AS is_sql
            , sal_and_sql.stage_name AS stage_name_ocr
            , sal_and_sql.prior_stage AS prior_stage_ocr
            , sal_and_sql.opportunity_created_date
            --, sal_and_sql.sal_sql_opportunity_owner_id
           --  , sal_and_sql.sal_sql_opportunity_owner
            -- , sqlnew.sql_opportunity_owner_id
           --  , sqlnew.sql_opportunity_owner
            , salesforce_account.demandbase_intent_level_c as demandbase_intent_level
            , campaign_members.demandbase_engagement_minutes_three_mnth
            , campaign_members.demandbase_engagement_minutes_seven_days
            , campaign_members.lead_score_demographic
            , campaign_members.lead_score_behavioral
            , campaign_members.lead_score_total
            , pal.flag_pql
            , pal.pd_account_id_c
            , campaigns.tactic_owner_team_c as tactic_owner_team
            , sqlnew.oppcr_created_date as sql_date_new
            , sqlnew.stage_name
            , sqlnew.type as opp_type
            , sqlnew.opp_id as sql_opp_id
            , case when openopp.opp_id is not null then 1 else 0 end as open_opp_account
            , case when openopp.created_date<=campaign_start_date then 1 else 0 end as open_opp_before_campaign_start
            , cmpi.interest as Product_Interest
            , salesforce_account.GLOBAL_2000_ACCOUNT_C as global_2kacc
            , salesforce_account.Global_2000_Status_c as Global_2000_Status
            , salesforce_account.is_pd_org_c AS pdorg_eligible
            , salesforce_account.abm_tier_c as abm_tier
            , salesforce_account.COMPANY_TIER_C as company_tier --added Company_tier field used for AI Native Startups
            , CASE 
                WHEN salesforce_account.COMPANY_TIER_C IN ('Tier 1', 'Tier 2')  AND salesforce_account.ACCOUNT_SOURCE IN ('Pitchbook', 'Forbes') THEN 'TRUE'
                ELSE 'FALSE'
            END AS ai_native_flag
            , salesforce_account.ACCOUNT_SOURCE
            , salesforce_account.SAA_S_METRICS_CUSTOMER_ID_STAMP_C
            , salesforce_account.abr_strategy_c as abr_strategy
            , every_mql.is_mql_new
            , every_mql.mql_reached as every_mql_reached
            , salesforce_account.pager_duty_industry_c as pagerduty_industry
            , salesforce_account.icpgrade_c AS icp_grade
            , salesforce_account.fml_icpgrade_c AS fml_icp_grade
            , salesforce_account.Account_Sumary_Propensity_to_Buy_c AS ptb_grade

            ,CASE 
                WHEN salesforce_account.REVENUE_SEGMENT_STAMP_C IS NULL OR salesforce_account.REVENUE_SEGMENT_STAMP_C = 'Lower SMB <$10M' THEN 'Lower SMB < $10M'
                WHEN salesforce_account.REVENUE_SEGMENT_STAMP_C = 'Upper SMB $10M - $50M' THEN 'Upper SMB $10M - $50M'
                WHEN salesforce_account.REVENUE_SEGMENT_STAMP_C = 'Lower MM $50M - $500M' THEN 'Lower MM $50M - $500M'
                WHEN salesforce_account.REVENUE_SEGMENT_STAMP_C = 'Upper MM $500M - $1B' THEN 'Upper MM $500M - $1B'
                WHEN salesforce_account.REVENUE_SEGMENT_STAMP_C = 'ENT >$1B' THEN 'ENT > $1B'
                ELSE 'Unknown'
             END AS revenue_stamp
         ,CASE
            WHEN REVENUE_SEGMENT_STAMP_C IN ('Lower SMB <$10M', 'Lower MM $50M - $500M', 'Upper SMB $10M - $50M')
                OR REVENUE_SEGMENT_STAMP_C IS NULL THEN 'Commercial'
            WHEN REVENUE_SEGMENT_STAMP_C IN ('Upper MM $500M - $1B', 'ENT >$1B') THEN 'Enterprise'
            ELSE 'Unknown'
        END AS revenue_segment_grouped
             ,case 
                 when salesforce_account.TOTAL_ARR_C >= 1000000 then 'Crown Jewel'
                 when salesforce_account.TOTAL_ARR_C >= 500000 and TOTAL_ARR_C < 1000000 then '$500k - $1M Customer' end as jewel_status
            , mw.Marketing_Whitelist_c
FROM        PROD_ANALYTICS_DB.DW.MARKETING_PEOPLE
LEFT JOIN   PROD_ANALYTICS_DB.SALESFORCE.ACCOUNT salesforce_account ON marketing_people.salesforce_account_id = salesforce_account.id
LEFT JOIN   PROD_ANALYTICS_DB.SALESFORCE.USER account_owner ON salesforce_account.owner_id = account_owner.id
LEFT JOIN   pd_account_leads pal on marketing_people.id=pal.person_id
LEFT JOIN   "PROD_ANALYTICS_DB"."BI_ANALYTICS"."PRODUCT_INTELLIGENCE_TRIAL_ENGAGEMENT" trial_engage on pal.pd_account_id_c = trial_engage.pd_account_id
INNER JOIN  campaign_members ON marketing_people.id = campaign_members.lead_or_contact_id
INNER JOIN  (
     SELECT 
          c.id campaign_id,
          u.name AS campaign_owner_name,
          c.* 
     FROM PROD_ANALYTICS_DB.SALESFORCE.CAMPAIGN c 
     LEFT JOIN PROD_ANALYTICS_DB.SALESFORCE.USER u ON c.owner_id = u.id
     WHERE NOT c.is_deleted
     AND NOT c.type ilike 'operational'
     -- [TEST FILTER 30NOV26] limit to PDRP tactics (tactic_name = campaigns.name); remove before publishing
    -- AND c.name ILIKE '%PDRP%'
) campaigns USING (campaign_id)
LEFT JOIN   sal_and_sql ON marketing_people.id = sal_and_sql.marketing_people_id AND TO_DATE(campaign_members.created_date) <= sal_and_sql.mql_date
LEFT JOIN sql_new sqlnew on marketing_people.id=sqlnew.id
LEFT JOIN openopps openopp on marketing_people.salesforce_account_id=openopp.account_id
LEFT JOIN PROD_ANALYTICS_DB.DW.CAMPAIGN_MEMBER_PRODUCT_INTEREST cmpi on campaign_members.campaign_member_id = cmpi.campaign_member_id
LEFT JOIN every_mql on marketing_people.id=every_mql.id
LEFT JOIN 
(
select a.id, a.name, b.name as role from PROD_ANALYTICS_DB.SALESFORCE.user a
join PROD_ANALYTICS_DB.SALESFORCE.USER_ROLE b on a.user_role_id=b.id
) usr on marketing_people.lead_or_account_owner=usr.name
left join Marketing_whitelist mw on marketing_people.id = mw.Lead_or_contact_ID
left join parent_campaigns on campaigns.id = parent_campaigns.tactic_id

-- order by created_date desc
-- limit 2000

;
