-- V2: small, stable reference data that every environment needs.

INSERT INTO dbo.room_types (type_name, max_guests)
VALUES
(N'Single', 1),
(N'Double', 2),
(N'Twin', 2),
(N'Family', 4),
(N'Suite', 3);

INSERT INTO dbo.countries (iso_code, country_name)
VALUES
('TH', N'Thailand'),
('SG', N'Singapore'),
('MY', N'Malaysia'),
('ID', N'Indonesia'),
('VN', N'Vietnam'),
('PH', N'Philippines'),
('JP', N'Japan'),
('KR', N'South Korea'),
('CN', N'China'),
('HK', N'Hong Kong'),
('TW', N'Taiwan'),
('IN', N'India'),
('MM', N'Myanmar'),
('KH', N'Cambodia'),
('LA', N'Laos'),
('AU', N'Australia'),
('NZ', N'New Zealand'),
('US', N'United States'),
('GB', N'United Kingdom'),
('FR', N'France'),
('DE', N'Germany'),
('IT', N'Italy'),
('ES', N'Spain'),
('AE', N'United Arab Emirates'),
('TR', N'Turkey');
