-- ============================================================
-- reviewsschema.sql  (FIXED)
-- External schema pointing to YOUR S3 raw bucket (CSV format)
--
-- FIX 1 (CRITICAL — PRIMARY CRASH CAUSE):
--   Changed ROW FORMAT from naive DELIMITED to OpenCSVSerde.
--   The original ROW FORMAT DELIMITED FIELDS TERMINATED BY ','
--   has zero awareness of RFC-4180 quoting. When review_body
--   contains commas inside double-quotes Redshift splits there
--   too, shifting every subsequent column.  date_of_experience
--   then receives a fragment of review text instead of a date,
--   and TO_DATE throws "Error converting text to date" (code 8001).
--   OpenCSVSerde honours the double-quote escape convention and
--   parses the file correctly.
--
-- FIX 2 (schema correctness):
--   Column names renamed to reflect what the CSV actually contains.
--   The CSV has no 'asin' column; position 3 is 'country' (e.g. 'US').
--   The CSV has no 'user_id' column; position 2 is 'profile_link'.
--   etl.sql references these names, so both files are updated together.
--
-- FIX 3 (type correctness):
--   review_count_raw declared as VARCHAR(30) instead of INT.
--   The CSV stores "1 review" / "9 reviews" (text).  Declaring it
--   INT caused Spectrum to NULL every value silently.  The numeric
--   extraction is done in etl.sql via REGEXP_SUBSTR.
-- ============================================================
 
CREATE EXTERNAL SCHEMA IF NOT EXISTS amzreviews
FROM data catalog
DATABASE 'dev'
IAM_ROLE 'arn:aws:iam::914216784354:role/DataPipeline-RedshiftRole'
CREATE EXTERNAL DATABASE IF NOT EXISTS;
 
-- Drop and recreate so schema changes take effect cleanly.
-- (Spectrum external tables are metadata-only; no data is dropped.)
DROP TABLE IF EXISTS amzreviews.reviews;
 
CREATE EXTERNAL TABLE amzreviews.reviews (
    -- pos 1 → CSV "Reviewer Name"
    reviewer_name       VARCHAR(512),
 
    -- pos 2 → CSV "Profile Link"  (/users/<hex_id>)
    profile_link        VARCHAR(512),
 
    -- pos 3 → CSV "Country"  (e.g. 'US', 'GB', 'AU')
    --   NOTE: the source CSV contains no ASIN column.
    --   If a product ASIN is required it must be joined from another source.
    country             VARCHAR(10),
 
    -- pos 4 → CSV "Review Count"  stored as "N review(s)" — keep as VARCHAR;
    --   numeric extraction is handled in etl.sql via REGEXP_SUBSTR.
    review_count_raw    VARCHAR(30),
 
    -- pos 5 → CSV "Review Date"   e.g. "2024-09-16T13:44:26.000Z"
    review_date         VARCHAR(30),
 
    -- pos 6 → CSV "Rating"        e.g. "Rated 1 out of 5 stars"
    rating              VARCHAR(50),
 
    -- pos 7 → CSV "Review Title"
    review_title        VARCHAR(512),
 
    -- pos 8 → CSV "Review Text"   free text; contains commas → MUST use OpenCSVSerde
    review_body         VARCHAR(MAX),
 
    -- pos 9 → CSV "Date of Experience"  e.g. "September 16, 2024"
    date_of_experience  VARCHAR(30)
)
-- FIX 1: OpenCSVSerde correctly handles RFC-4180 quoting.
-- Fields wrapped in double-quotes (including those containing commas)
-- are parsed as a single column value, not split on the interior commas.
ROW FORMAT SERDE 'org.apache.hadoop.hive.serde2.OpenCSVSerde'
WITH SERDEPROPERTIES (
    'separatorChar' = ',',
    'quoteChar'     = '"',
    'escapeChar'    = '\\'
)
STORED AS TEXTFILE
LOCATION 's3://etl-redshift-rawbucket-mhs/'
TABLE PROPERTIES (
    'skip.header.line.count' = '1',
    'serialization.null.format' = ''
);
 
 
-- ============================================================
-- Internal (materialized) Redshift table  (unchanged)
-- This is where processed, query-ready data lands.
-- ============================================================
 
CREATE TABLE IF NOT EXISTS public.reviews (
    reviewer_name       VARCHAR(512),       -- was reviewer_profile; renamed to match CSV
    profile_link        VARCHAR(512),       -- was user_id; renamed to match CSV
    country             VARCHAR(10),        -- was asin; CSV has country code, not ASIN
    review_count        INT,                -- extracted integer stored here after ETL
    review_date         DATE,
    star_rating         SMALLINT,
    review_title        VARCHAR(512),
    review_body         VARCHAR(MAX),
    date_of_experience  DATE
)
DISTKEY (country)   -- distribute by country (ASIN unavailable in source)
SORTKEY (review_date);