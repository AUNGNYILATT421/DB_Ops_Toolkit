-- PostgreSQL port of the MSSQL schema (db/mssql/migrations/V1, V4).

CREATE TABLE countries (
    country_id SMALLINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    iso_code CHAR(2) NOT NULL UNIQUE,
    country_name VARCHAR(100) NOT NULL
);

CREATE TABLE cities (
    city_id INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    country_id SMALLINT NOT NULL REFERENCES countries (country_id),
    city_name VARCHAR(100) NOT NULL
);

CREATE TABLE hotels (
    hotel_id INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    city_id INT NOT NULL REFERENCES cities (city_id),
    hotel_name VARCHAR(200) NOT NULL,
    star_rating SMALLINT NOT NULL CHECK (star_rating BETWEEN 1 AND 5),
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE room_types (
    room_type_id SMALLINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    type_name VARCHAR(50) NOT NULL UNIQUE,
    max_guests SMALLINT NOT NULL
);

CREATE TABLE rooms (
    room_id INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    hotel_id INT NOT NULL REFERENCES hotels (hotel_id),
    room_type_id SMALLINT NOT NULL REFERENCES room_types (room_type_id),
    base_price NUMERIC(10, 2) NOT NULL CHECK (base_price > 0)
);

CREATE TABLE customers (
    customer_id INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    email VARCHAR(254) NOT NULL UNIQUE,
    full_name VARCHAR(200) NOT NULL,
    country_id SMALLINT NOT NULL REFERENCES countries (country_id),
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE bookings (
    booking_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    customer_id INT NOT NULL REFERENCES customers (customer_id),
    room_id INT NOT NULL REFERENCES rooms (room_id),
    check_in DATE NOT NULL,
    check_out DATE NOT NULL,
    booking_status VARCHAR(10) NOT NULL CHECK (booking_status IN ('PENDING', 'CONFIRMED', 'CANCELLED')),
    total_amount NUMERIC(12, 2) NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    CHECK (check_out > check_in)
);

CREATE TABLE payments (
    payment_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    booking_id BIGINT NOT NULL REFERENCES bookings (booking_id),
    payment_method VARCHAR(20) NOT NULL CHECK (payment_method IN ('CARD', 'WALLET', 'BANK_TRANSFER')),
    amount NUMERIC(12, 2) NOT NULL,
    paid_at TIMESTAMPTZ NOT NULL,
    payment_status VARCHAR(10) NOT NULL CHECK (payment_status IN ('PAID', 'REFUNDED', 'FAILED'))
);

CREATE INDEX ix_cities_country ON cities (country_id);
CREATE INDEX ix_customers_country ON customers (country_id);
CREATE INDEX ix_payments_booking ON payments (booking_id);
CREATE INDEX ix_bookings_room_checkin ON bookings (room_id, check_in) INCLUDE (check_out, booking_status, total_amount);
CREATE INDEX ix_bookings_customer_checkin ON bookings (customer_id, check_in DESC);
CREATE INDEX ix_hotels_city ON hotels (city_id) INCLUDE (hotel_name, star_rating);
CREATE INDEX ix_rooms_hotel ON rooms (hotel_id);
