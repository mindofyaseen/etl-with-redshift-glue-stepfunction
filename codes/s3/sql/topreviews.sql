-- ============================================================
-- topreviews.sql  (FIXED)
-- Export top-reviewed products to your processed S3 bucket
--
-- FIX: Column names updated to match the corrected public.reviews
--   table definition (reviewer_name replaces reviewer_profile;
--   profile_link replaces user_id; country replaces asin).
-- ============================================================
 
UNLOAD (
    '
    SELECT
        reviewer_name,
        profile_link,
        country,
        review_title,
        star_rating,
        review_count,
        review_body,
        review_date,
        date_of_experience,
        AVG(star_rating) OVER (PARTITION BY country)   AS avg_star_rating_per_country,
        COUNT(*)         OVER (PARTITION BY country)   AS total_reviews_per_country
    FROM public.reviews
    WHERE star_rating IS NOT NULL
    ORDER BY
        star_rating         DESC,
        review_count        DESC,
        date_of_experience  DESC
    '
)
TO 's3://etl-redshift-processedbucket-mhs/topreviews/'
IAM_ROLE 'arn:aws:iam::914216784354:role/DataPipeline-RedshiftRole'
FORMAT AS PARQUET
ALLOWOVERWRITE
PARALLEL ON;