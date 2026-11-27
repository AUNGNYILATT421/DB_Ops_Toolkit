-- Before/after benchmark for the city revenue report.
--   Scenario 1: original query (non-SARGable YEAR()/MONTH()), tuning indexes from V4 disabled
--   Scenario 2: original query, tuning indexes enabled
--   Scenario 3: rewritten SARGable query, tuning indexes enabled
-- Each scenario runs once to warm the cache, then $(RUNS) timed runs; we report the average.
SET NOCOUNT ON;

DECLARE @runs INT = $(RUNS);
DECLARE @city_id INT = (
    SELECT TOP (1) h.city_id FROM dbo.hotels AS h GROUP BY h.city_id ORDER BY COUNT(*) DESC
);
DECLARE @from DATE = '2026-03-01', @to DATE = '2026-04-01';
DECLARE @i INT, @t DATETIME2(7), @reads BIGINT;
DECLARE @sink TABLE (hotel_id INT, hotel_name NVARCHAR(200), bookings INT, revenue DECIMAL(18, 2));
DROP TABLE IF EXISTS #results;
CREATE TABLE #results (scenario VARCHAR(60), avg_ms DECIMAL(10, 1), avg_logical_reads BIGINT);

-------------------------------------------------------------------------------
-- Scenario 1: no tuning indexes
ALTER INDEX ix_bookings_room_checkin ON dbo.bookings DISABLE;
ALTER INDEX ix_bookings_customer_checkin ON dbo.bookings DISABLE;
ALTER INDEX ix_hotels_city ON dbo.hotels DISABLE;
ALTER INDEX ix_rooms_hotel ON dbo.rooms DISABLE;

SET @i = 0;
WHILE @i <= @runs
BEGIN
    IF @i = 1 SELECT @t = SYSDATETIME(), @reads = logical_reads FROM sys.dm_exec_requests WHERE session_id = @@SPID;
    DELETE FROM @sink;
    INSERT INTO @sink
    SELECT h.hotel_id, h.hotel_name, COUNT(*), SUM(b.total_amount)
    FROM dbo.bookings AS b
    INNER JOIN dbo.rooms AS r ON b.room_id = r.room_id
    INNER JOIN dbo.hotels AS h ON r.hotel_id = h.hotel_id
    WHERE h.city_id = @city_id AND YEAR(b.check_in) = 2026 AND MONTH(b.check_in) = 3 AND b.booking_status = 'CONFIRMED'
    GROUP BY h.hotel_id, h.hotel_name
    OPTION (RECOMPILE);
    SET @i += 1;
END;
INSERT INTO #results
SELECT '1. original query, no tuning indexes',
    DATEDIFF(MICROSECOND, @t, SYSDATETIME()) / 1000.0 / @runs,
    (logical_reads - @reads) / @runs
FROM sys.dm_exec_requests WHERE session_id = @@SPID;

-------------------------------------------------------------------------------
-- Rebuild = re-enable the indexes.
ALTER INDEX ix_bookings_room_checkin ON dbo.bookings REBUILD;
ALTER INDEX ix_bookings_customer_checkin ON dbo.bookings REBUILD;
ALTER INDEX ix_hotels_city ON dbo.hotels REBUILD;
ALTER INDEX ix_rooms_hotel ON dbo.rooms REBUILD;

-- Scenario 2: indexes, original query
SET @i = 0;
WHILE @i <= @runs
BEGIN
    IF @i = 1 SELECT @t = SYSDATETIME(), @reads = logical_reads FROM sys.dm_exec_requests WHERE session_id = @@SPID;
    DELETE FROM @sink;
    INSERT INTO @sink
    SELECT h.hotel_id, h.hotel_name, COUNT(*), SUM(b.total_amount)
    FROM dbo.bookings AS b
    INNER JOIN dbo.rooms AS r ON b.room_id = r.room_id
    INNER JOIN dbo.hotels AS h ON r.hotel_id = h.hotel_id
    WHERE h.city_id = @city_id AND YEAR(b.check_in) = 2026 AND MONTH(b.check_in) = 3 AND b.booking_status = 'CONFIRMED'
    GROUP BY h.hotel_id, h.hotel_name
    OPTION (RECOMPILE);
    SET @i += 1;
END;
INSERT INTO #results
SELECT '2. original query, tuning indexes',
    DATEDIFF(MICROSECOND, @t, SYSDATETIME()) / 1000.0 / @runs,
    (logical_reads - @reads) / @runs
FROM sys.dm_exec_requests WHERE session_id = @@SPID;

-- Scenario 3: indexes, SARGable date range
SET @i = 0;
WHILE @i <= @runs
BEGIN
    IF @i = 1 SELECT @t = SYSDATETIME(), @reads = logical_reads FROM sys.dm_exec_requests WHERE session_id = @@SPID;
    DELETE FROM @sink;
    INSERT INTO @sink
    SELECT h.hotel_id, h.hotel_name, COUNT(*), SUM(b.total_amount)
    FROM dbo.bookings AS b
    INNER JOIN dbo.rooms AS r ON b.room_id = r.room_id
    INNER JOIN dbo.hotels AS h ON r.hotel_id = h.hotel_id
    WHERE h.city_id = @city_id AND b.check_in >= @from AND b.check_in < @to AND b.booking_status = 'CONFIRMED'
    GROUP BY h.hotel_id, h.hotel_name
    OPTION (RECOMPILE);
    SET @i += 1;
END;
INSERT INTO #results
SELECT '3. rewritten query, tuning indexes',
    DATEDIFF(MICROSECOND, @t, SYSDATETIME()) / 1000.0 / @runs,
    (logical_reads - @reads) / @runs
FROM sys.dm_exec_requests WHERE session_id = @@SPID;

SELECT
    scenario,
    avg_ms,
    avg_logical_reads,
    speedup_vs_1 = CAST(FIRST_VALUE(avg_ms) OVER (ORDER BY scenario) / NULLIF(avg_ms, 0) AS DECIMAL(10, 1))
FROM #results
ORDER BY scenario;
