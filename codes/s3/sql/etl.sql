-- ============================================================
-- etl.sql  (FIXED)
-- Load and transform Amazon_Reviews.csv into public.reviews
--
-- FIX 1 (CRITICAL): reviewsschema.sql now uses OpenCSVSerde so
--   column boundaries are parsed correctly. date_of_experience
--   now reliably receives "September 16, 2024" instead of a
--   fragment of review_body text, eliminating the TO_DATE crash.
--
-- FIX 2: Column names updated to match the corrected external
--   table definition (reviewer_name, profile_link, country,
--   review_count_raw). The INSERT target list is updated too.
--
-- FIX 3: review_count is now extracted from the VARCHAR field
--   "review_count_raw" using REGEXP_SUBSTR, matching the pattern
--   "N review(s)" present in the CSV (e.g. "9 reviews" → 9).
--
-- FIX 4: date_of_experience REPLACE/TRIM guard is retained.
--   OpenCSVSerde strips the surrounding double-quotes already, so
--   the REPLACE call is now a harmless no-op — but keeping it costs
--   nothing and protects against any future quoting edge cases.
-- ============================================================
 
TRUNCATE TABLE public.reviews;
 
INSERT INTO public.reviews (
    reviewer_name,
    profile_link,
    country,
    review_count,
    review_date,
    star_rating,
    review_title,
    review_body,
    date_of_experience
)
SELECT
    reviewer_name,
    profile_link,
    country,
 
    -- FIX 3: review_count_raw = "9 reviews" → extract leading integer.
    -- REGEXP_SUBSTR returns the first run of digits; CAST to INT.
    -- Returns NULL for rows where no digits are found (safe fallback).
    CAST(
        NULLIF(REGEXP_SUBSTR(review_count_raw, '[0-9]+'), '')
    AS INT)                                                             AS review_count,
 
    -- Parse review_date: format is "2024-09-16T13:44:26.000Z"
    -- LEFT(10) safely extracts "2024-09-16" (all rows confirmed ≥ 10 chars).
    CAST(LEFT(review_date, 10) AS DATE)                                AS review_date,
 
    -- Extract numeric star rating from "Rated 3 out of 5 stars".
    CAST(
        REGEXP_SUBSTR(rating, '[0-9]+')
    AS SMALLINT)                                                        AS star_rating,
 
    review_title,
    review_body,
 
    -- Parse date_of_experience.
    -- With OpenCSVSerde the surrounding double-quotes are already stripped
    -- by the time Spectrum delivers the value.  The REPLACE/TRIM guard is
    -- kept as a defensive layer in case of edge-case whitespace.
    -- TO_DATE format: 'Month DD, YYYY'
    --   'Month' = full English month name (January … December)
    --   'DD'    = zero-padded two-digit day  (all CSV values confirmed 2-digit)
    --   'YYYY'  = four-digit year
    CASE
        WHEN date_of_experience IS NULL                          THEN NULL
        WHEN TRIM(REPLACE(date_of_experience, '"', '')) = ''    THEN NULL
        ELSE TO_DATE(
                 TRIM(REPLACE(date_of_experience, '"', '')),
                 'Month DD, YYYY'
             )
    END                                                                 AS date_of_experience
 
FROM amzreviews.reviews
WHERE
    -- Only load records with a valid rating string
    rating IS NOT NULL
    AND TRIM(rating) <> ''
 
    -- Guard against NULL or empty review_date before casting
    AND review_date IS NOT NULL
    AND TRIM(review_date) <> ''
 
    -- Only load records from 2023 onwards
    AND CAST(LEFT(review_date, 10) AS DATE) >= '2023-01-01';