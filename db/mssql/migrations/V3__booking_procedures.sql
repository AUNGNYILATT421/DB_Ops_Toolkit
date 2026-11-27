-- V3: stored procedures the application calls.

CREATE OR ALTER PROCEDURE dbo.usp_search_available_rooms
    @city_id INT,
    @check_in DATE,
    @check_out DATE,
    @guests TINYINT = 2
AS
BEGIN
    SET NOCOUNT ON;

    SELECT TOP (50)
        h.hotel_id,
        h.hotel_name,
        h.star_rating,
        r.room_id,
        rt.type_name,
        r.base_price
    FROM dbo.hotels AS h
    INNER JOIN dbo.rooms AS r ON h.hotel_id = r.hotel_id
    INNER JOIN dbo.room_types AS rt ON r.room_type_id = rt.room_type_id
    WHERE
        h.city_id = @city_id
        AND rt.max_guests >= @guests
        AND NOT EXISTS (
            SELECT 1
            FROM dbo.bookings AS b
            WHERE
                b.room_id = r.room_id
                AND b.booking_status <> 'CANCELLED'
                AND b.check_in < @check_out
                AND b.check_out > @check_in
        )
    ORDER BY h.star_rating DESC, r.base_price ASC;
END;
GO

CREATE OR ALTER PROCEDURE dbo.usp_create_booking
    @customer_id INT,
    @room_id INT,
    @check_in DATE,
    @check_out DATE,
    @booking_id BIGINT OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    BEGIN TRANSACTION;

    -- UPDLOCK + HOLDLOCK serialises overlapping bookings for the same room, preventing double booking.
    IF EXISTS (
        SELECT 1
        FROM dbo.bookings WITH (UPDLOCK, HOLDLOCK)
        WHERE
            room_id = @room_id
            AND booking_status <> 'CANCELLED'
            AND check_in < @check_out
            AND check_out > @check_in
    )
    BEGIN
        ROLLBACK TRANSACTION;
        THROW 50001, 'Room is already booked for these dates.', 1;
    END;

    INSERT INTO dbo.bookings (customer_id, room_id, check_in, check_out, booking_status, total_amount)
    SELECT
        @customer_id AS customer_id,
        r.room_id,
        @check_in AS check_in,
        @check_out AS check_out,
        'CONFIRMED' AS booking_status,
        r.base_price * DATEDIFF(DAY, @check_in, @check_out) AS total_amount
    FROM dbo.rooms AS r
    WHERE r.room_id = @room_id;

    SET @booking_id = SCOPE_IDENTITY();

    COMMIT TRANSACTION;
END;
GO
