-- Post-migration tests. Any failed check THROWs, so sqlcmd -b exits non-zero and CI fails.
SET NOCOUNT ON;
SET XACT_ABORT ON;

-- 1. All 8 tables exist.
IF (SELECT COUNT(*) FROM sys.tables WHERE name IN (
        'countries', 'cities', 'hotels', 'room_types', 'rooms', 'customers', 'bookings', 'payments')) <> 8
    THROW 50100, 'FAIL: expected 8 core tables', 1;

-- 2. Every foreign key is trusted (not created WITH NOCHECK).
IF EXISTS (SELECT 1 FROM sys.foreign_keys WHERE is_not_trusted = 1 OR is_disabled = 1)
    THROW 50101, 'FAIL: untrusted or disabled foreign key found', 1;

-- 3. Tuning indexes from V4 are present and enabled.
IF (SELECT COUNT(*) FROM sys.indexes WHERE is_disabled = 0 AND name IN (
        'ix_bookings_room_checkin', 'ix_bookings_customer_checkin', 'ix_hotels_city', 'ix_rooms_hotel')) <> 4
    THROW 50102, 'FAIL: tuning indexes missing or disabled', 1;

-- 4. Reference data loaded.
IF (SELECT COUNT(*) FROM dbo.room_types) <> 5 THROW 50103, 'FAIL: room_types not seeded', 1;

-- 5. Behaviour: booking procedure works and blocks double booking. Test rows are deleted afterwards.
DECLARE @city INT, @hotel INT, @room INT, @cust INT, @id BIGINT, @blocked BIT = 0, @total DECIMAL(12, 2);
INSERT INTO dbo.cities (country_id, city_name) VALUES (1, N'CI Test City'); SET @city = SCOPE_IDENTITY();
INSERT INTO dbo.hotels (city_id, hotel_name, star_rating) VALUES (@city, N'CI Test Hotel', 4); SET @hotel = SCOPE_IDENTITY();
INSERT INTO dbo.rooms (hotel_id, room_type_id, base_price) VALUES (@hotel, 2, 100.00); SET @room = SCOPE_IDENTITY();
INSERT INTO dbo.customers (email, full_name, country_id) VALUES ('ci-test@example.com', N'CI Test', 1);
SET @cust = SCOPE_IDENTITY();

EXEC dbo.usp_create_booking @cust, @room, '2030-01-10', '2030-01-13', @id OUTPUT;
SELECT @total = total_amount FROM dbo.bookings WHERE booking_id = @id;

SET XACT_ABORT OFF;
BEGIN TRY
    EXEC dbo.usp_create_booking @cust, @room, '2030-01-12', '2030-01-14', @id OUTPUT;
END TRY
BEGIN CATCH
    IF ERROR_NUMBER() = 50001 SET @blocked = 1;
END CATCH;
SET XACT_ABORT ON;

DELETE FROM dbo.bookings WHERE customer_id = @cust;
DELETE FROM dbo.customers WHERE customer_id = @cust;
DELETE FROM dbo.rooms WHERE room_id = @room;
DELETE FROM dbo.hotels WHERE hotel_id = @hotel;
DELETE FROM dbo.cities WHERE city_id = @city;

IF @total <> 300.00 THROW 50104, 'FAIL: booking total should be 3 nights x 100', 1;
IF @blocked = 0 THROW 50105, 'FAIL: overlapping booking was not rejected', 1;

PRINT 'All schema tests passed.';
