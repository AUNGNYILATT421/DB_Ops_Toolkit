-- V1: core hotel-booking schema (3NF, 8 tables).
-- See docs/er_diagram.md for the ER diagram.

CREATE TABLE dbo.countries (
    country_id SMALLINT IDENTITY (1, 1) NOT NULL,
    iso_code CHAR(2) NOT NULL,
    country_name NVARCHAR(100) NOT NULL,
    CONSTRAINT pk_countries PRIMARY KEY CLUSTERED (country_id),
    CONSTRAINT uq_countries_iso UNIQUE (iso_code)
);

CREATE TABLE dbo.cities (
    city_id INT IDENTITY (1, 1) NOT NULL,
    country_id SMALLINT NOT NULL,
    city_name NVARCHAR(100) NOT NULL,
    CONSTRAINT pk_cities PRIMARY KEY CLUSTERED (city_id),
    CONSTRAINT fk_cities_countries FOREIGN KEY (country_id) REFERENCES dbo.countries (country_id)
);

CREATE TABLE dbo.hotels (
    hotel_id INT IDENTITY (1, 1) NOT NULL,
    city_id INT NOT NULL,
    hotel_name NVARCHAR(200) NOT NULL,
    star_rating TINYINT NOT NULL,
    created_at DATETIME2(0) NOT NULL CONSTRAINT df_hotels_created DEFAULT (SYSUTCDATETIME()),
    CONSTRAINT pk_hotels PRIMARY KEY CLUSTERED (hotel_id),
    CONSTRAINT fk_hotels_cities FOREIGN KEY (city_id) REFERENCES dbo.cities (city_id),
    CONSTRAINT ck_hotels_star CHECK (star_rating BETWEEN 1 AND 5)
);

CREATE TABLE dbo.room_types (
    room_type_id TINYINT IDENTITY (1, 1) NOT NULL,
    type_name NVARCHAR(50) NOT NULL,
    max_guests TINYINT NOT NULL,
    CONSTRAINT pk_room_types PRIMARY KEY CLUSTERED (room_type_id),
    CONSTRAINT uq_room_types_name UNIQUE (type_name)
);

CREATE TABLE dbo.rooms (
    room_id INT IDENTITY (1, 1) NOT NULL,
    hotel_id INT NOT NULL,
    room_type_id TINYINT NOT NULL,
    base_price DECIMAL(10, 2) NOT NULL,
    CONSTRAINT pk_rooms PRIMARY KEY CLUSTERED (room_id),
    CONSTRAINT fk_rooms_hotels FOREIGN KEY (hotel_id) REFERENCES dbo.hotels (hotel_id),
    CONSTRAINT fk_rooms_room_types FOREIGN KEY (room_type_id) REFERENCES dbo.room_types (room_type_id),
    CONSTRAINT ck_rooms_price CHECK (base_price > 0)
);

CREATE TABLE dbo.customers (
    customer_id INT IDENTITY (1, 1) NOT NULL,
    email VARCHAR(254) NOT NULL,
    full_name NVARCHAR(200) NOT NULL,
    country_id SMALLINT NOT NULL,
    created_at DATETIME2(0) NOT NULL CONSTRAINT df_customers_created DEFAULT (SYSUTCDATETIME()),
    CONSTRAINT pk_customers PRIMARY KEY CLUSTERED (customer_id),
    CONSTRAINT uq_customers_email UNIQUE (email),
    CONSTRAINT fk_customers_countries FOREIGN KEY (country_id) REFERENCES dbo.countries (country_id)
);

CREATE TABLE dbo.bookings (
    booking_id BIGINT IDENTITY (1, 1) NOT NULL,
    customer_id INT NOT NULL,
    room_id INT NOT NULL,
    check_in DATE NOT NULL,
    check_out DATE NOT NULL,
    booking_status VARCHAR(10) NOT NULL,
    total_amount DECIMAL(12, 2) NOT NULL,
    created_at DATETIME2(0) NOT NULL CONSTRAINT df_bookings_created DEFAULT (SYSUTCDATETIME()),
    CONSTRAINT pk_bookings PRIMARY KEY CLUSTERED (booking_id),
    CONSTRAINT fk_bookings_customers FOREIGN KEY (customer_id) REFERENCES dbo.customers (customer_id),
    CONSTRAINT fk_bookings_rooms FOREIGN KEY (room_id) REFERENCES dbo.rooms (room_id),
    CONSTRAINT ck_bookings_dates CHECK (check_out > check_in),
    CONSTRAINT ck_bookings_status CHECK (booking_status IN ('PENDING', 'CONFIRMED', 'CANCELLED'))
);

CREATE TABLE dbo.payments (
    payment_id BIGINT IDENTITY (1, 1) NOT NULL,
    booking_id BIGINT NOT NULL,
    payment_method VARCHAR(20) NOT NULL,
    amount DECIMAL(12, 2) NOT NULL,
    paid_at DATETIME2(0) NOT NULL,
    payment_status VARCHAR(10) NOT NULL,
    CONSTRAINT pk_payments PRIMARY KEY CLUSTERED (payment_id),
    CONSTRAINT fk_payments_bookings FOREIGN KEY (booking_id) REFERENCES dbo.bookings (booking_id),
    CONSTRAINT ck_payments_method CHECK (payment_method IN ('CARD', 'WALLET', 'BANK_TRANSFER')),
    CONSTRAINT ck_payments_status CHECK (payment_status IN ('PAID', 'REFUNDED', 'FAILED'))
);

-- Foreign-key indexes that every join needs (the tuning indexes come in V4).
CREATE NONCLUSTERED INDEX ix_cities_country ON dbo.cities (country_id);
CREATE NONCLUSTERED INDEX ix_customers_country ON dbo.customers (country_id);
CREATE NONCLUSTERED INDEX ix_payments_booking ON dbo.payments (booking_id);
