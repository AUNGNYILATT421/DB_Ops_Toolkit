-- Small development dataset for PostgreSQL (generate_series, set-based).

INSERT INTO room_types (type_name, max_guests)
VALUES ('Single', 1), ('Double', 2), ('Twin', 2), ('Family', 4), ('Suite', 3);

INSERT INTO countries (iso_code, country_name)
VALUES ('TH', 'Thailand'), ('SG', 'Singapore'), ('MY', 'Malaysia'), ('JP', 'Japan'), ('MM', 'Myanmar');

INSERT INTO cities (country_id, city_name)
SELECT c.country_id, c.country_name || ' City ' || g
FROM countries AS c CROSS JOIN generate_series(1, 10) AS g;

INSERT INTO hotels (city_id, hotel_name, star_rating)
SELECT (g % 50) + 1, 'Hotel ' || g, (g % 5) + 1 FROM generate_series(1, 1000) AS g;

INSERT INTO rooms (hotel_id, room_type_id, base_price)
SELECT h.hotel_id, (g % 5) + 1, round((20 + random() * 300)::numeric, 2)
FROM hotels AS h CROSS JOIN generate_series(1, 10) AS g;

INSERT INTO customers (email, full_name, country_id)
SELECT 'user' || g || '@example.com', 'Customer ' || g, (g % 5) + 1 FROM generate_series(1, 20000) AS g;

INSERT INTO bookings (customer_id, room_id, check_in, check_out, booking_status, total_amount)
SELECT
    s.customer_id, s.room_id, s.check_in, s.check_in + s.nights,
    CASE WHEN s.r < 0.8 THEN 'CONFIRMED' WHEN s.r < 0.92 THEN 'CANCELLED' ELSE 'PENDING' END,
    r.base_price * s.nights
FROM (
    SELECT
        (random() * 19999)::int + 1 AS customer_id,
        (random() * 9999)::int + 1 AS room_id,
        DATE '2025-01-01' + (random() * 729)::int AS check_in,
        (random() * 6)::int + 1 AS nights,
        random() AS r
    FROM generate_series(1, 100000)
) AS s
JOIN rooms AS r ON r.room_id = s.room_id;

ANALYZE;
