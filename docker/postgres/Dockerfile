# PostgreSQL image with the same hotel-booking schema, for teams on Postgres.
FROM postgres:16-alpine
ENV POSTGRES_DB=hotel_booking
COPY db/postgres/01_schema.sql db/postgres/02_seed.sql /docker-entrypoint-initdb.d/
HEALTHCHECK --interval=5s --timeout=3s --retries=20 CMD pg_isready -U "$POSTGRES_USER" -d hotel_booking || exit 1
