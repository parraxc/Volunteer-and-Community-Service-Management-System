INSERT INTO dim_date
SELECT CAST(strftime(d, '%Y%m%d') AS INTEGER),
       CAST(d AS DATE),
       year(d),
       quarter(d),
       CAST(year(d) AS VARCHAR) || '-Q' || CAST(quarter(d) AS VARCHAR),
       month(d),
       monthname(d),
       dayofweek(d),
       dayname(d)
FROM generate_series(DATE '2024-01-01', DATE '2028-12-31', INTERVAL 1 DAY) AS t(d);