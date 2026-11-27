-- Generates realistic-volume test data with set-based inserts (no row-by-row loops).
-- Run with sqlcmd variables, e.g.:
--   sqlcmd -d HotelBooking -v HOTELS=10000 CUSTOMERS=200000 BOOKINGS=1500000 -i seed_data.sql
-- Data is synthetic: overlapping bookings for the same room can occur; it exists for performance testing.
SET NOCOUNT ON;
SET XACT_ABORT ON;

IF EXISTS (SELECT 1 FROM dbo.hotels)
BEGIN
    PRINT 'Seed skipped: dbo.hotels already has data. To re-seed, start from a fresh database (docker compose down -v).';
    SET NOEXEC ON;
END;

DECLARE @hotels INT = $(HOTELS);
DECLARE @customers INT = $(CUSTOMERS);
DECLARE @bookings INT = $(BOOKINGS);
DECLARE @t0 DATETIME2 = SYSDATETIME();

-- Numbers table big enough for the largest insert batch.
DROP TABLE IF EXISTS #n;
SELECT TOP (500000) n = ROW_NUMBER() OVER (ORDER BY (SELECT NULL))
INTO #n
FROM sys.all_objects AS a CROSS JOIN sys.all_objects AS b;
CREATE UNIQUE CLUSTERED INDEX cx ON #n (n);

-- 20 cities per country.
INSERT INTO dbo.cities WITH (TABLOCK) (country_id, city_name)
SELECT c.country_id, CONCAT(c.country_name, N' City ', x.n)
FROM dbo.countries AS c
CROSS JOIN (SELECT n FROM #n WHERE n <= 20) AS x;

-- IDs are offset from the real minimum: identity values can have gaps (e.g. rows deleted by tests).
DECLARE @city_count INT = (SELECT COUNT(*) FROM dbo.cities);
DECLARE @city_min INT = (SELECT MIN(city_id) FROM dbo.cities);

INSERT INTO dbo.hotels WITH (TABLOCK) (city_id, hotel_name, star_rating)
SELECT (n % @city_count) + @city_min, CONCAT(N'Hotel ', n), (n % 5) + 1
FROM #n WHERE n <= @hotels;

-- 10 rooms per hotel.
INSERT INTO dbo.rooms WITH (TABLOCK) (hotel_id, room_type_id, base_price)
SELECT h.hotel_id, (x.n % 5) + 1, CAST(20 + (ABS(CHECKSUM(NEWID())) % 30000) / 100.0 AS DECIMAL(10, 2))
FROM dbo.hotels AS h
CROSS JOIN (SELECT n FROM #n WHERE n <= 10) AS x;

DECLARE @room_count INT = (SELECT COUNT(*) FROM dbo.rooms);
DECLARE @room_min INT = (SELECT MIN(room_id) FROM dbo.rooms);

INSERT INTO dbo.customers WITH (TABLOCK) (email, full_name, country_id)
SELECT CONCAT('user', n, '@example.com'), CONCAT(N'Customer ', n), (n % 25) + 1
FROM #n WHERE n <= @customers;

DECLARE @cust_min INT = (SELECT MIN(customer_id) FROM dbo.customers);

PRINT CONCAT('Reference + dimension data done in ', DATEDIFF(SECOND, @t0, SYSDATETIME()), ' s');

-- Bookings in batches of 250k to keep each transaction (and the log) small.
DECLARE @done INT = 0, @batch INT;
WHILE @done < @bookings
BEGIN
    SET @batch = IIF(@bookings - @done < 250000, @bookings - @done, 250000);

    -- Materialise the random values first. Joining directly on a NEWID()-based expression lets the
    -- optimizer re-evaluate it inside the join (rooms x numbers), which was ~1000x slower.
    DROP TABLE IF EXISTS #g;
    SELECT
        customer_id = (ABS(CHECKSUM(NEWID())) % @customers) + @cust_min,
        room_id = (ABS(CHECKSUM(NEWID())) % @room_count) + @room_min,
        check_in = DATEADD(DAY, ABS(CHECKSUM(NEWID())) % 730, CAST('2025-01-01' AS DATE)),
        nights = (ABS(CHECKSUM(NEWID())) % 7) + 1,
        r = ABS(CHECKSUM(NEWID())) % 100
    INTO #g
    FROM #n WHERE n <= @batch;

    INSERT INTO dbo.bookings WITH (TABLOCK)
        (customer_id, room_id, check_in, check_out, booking_status, total_amount, created_at)
    SELECT
        g.customer_id,
        g.room_id,
        g.check_in,
        DATEADD(DAY, g.nights, g.check_in),
        CASE WHEN g.r < 80 THEN 'CONFIRMED' WHEN g.r < 92 THEN 'CANCELLED' ELSE 'PENDING' END,
        r.base_price * g.nights,
        DATEADD(DAY, -(g.r % 60), CAST(g.check_in AS DATETIME2(0)))
    FROM #g AS g
    INNER JOIN dbo.rooms AS r ON g.room_id = r.room_id;

    SET @done += @batch;
    PRINT CONCAT('bookings: ', @done, ' / ', @bookings);
END;

-- One payment per booking that is not pending.
INSERT INTO dbo.payments WITH (TABLOCK) (booking_id, payment_method, amount, paid_at, payment_status)
SELECT
    b.booking_id,
    CASE b.booking_id % 3 WHEN 0 THEN 'CARD' WHEN 1 THEN 'WALLET' ELSE 'BANK_TRANSFER' END,
    b.total_amount,
    b.created_at,
    CASE WHEN b.booking_status = 'CANCELLED' THEN 'REFUNDED' ELSE 'PAID' END
FROM dbo.bookings AS b
WHERE b.booking_status <> 'PENDING';

UPDATE STATISTICS dbo.bookings WITH FULLSCAN;

SELECT t.name AS table_name, SUM(p.rows) AS row_count
FROM sys.tables AS t
INNER JOIN sys.partitions AS p ON t.object_id = p.object_id AND p.index_id IN (0, 1)
WHERE t.name <> 'flyway_schema_history'
GROUP BY t.name
ORDER BY row_count DESC;

PRINT CONCAT('Seed finished in ', DATEDIFF(SECOND, @t0, SYSDATETIME()), ' s');
SET NOEXEC OFF;
