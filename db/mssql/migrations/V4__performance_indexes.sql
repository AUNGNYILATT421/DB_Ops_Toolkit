-- V4: indexes added after query tuning (see tuning/README.md for the before/after numbers).

-- Room availability and revenue reports filter bookings by room and check-in date.
-- INCLUDE columns make it covering, so no key lookups back into the clustered index.
CREATE NONCLUSTERED INDEX ix_bookings_room_checkin
ON dbo.bookings (room_id, check_in)
INCLUDE (check_out, booking_status, total_amount);

-- Customer booking history page.
CREATE NONCLUSTERED INDEX ix_bookings_customer_checkin
ON dbo.bookings (customer_id, check_in DESC)
INCLUDE (room_id, booking_status, total_amount);

-- City search starts from hotels in a city, then their rooms.
CREATE NONCLUSTERED INDEX ix_hotels_city ON dbo.hotels (city_id) INCLUDE (hotel_name, star_rating);
CREATE NONCLUSTERED INDEX ix_rooms_hotel ON dbo.rooms (hotel_id) INCLUDE (room_type_id, base_price);
