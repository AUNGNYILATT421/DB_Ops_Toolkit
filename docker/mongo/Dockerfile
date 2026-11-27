# MongoDB image for the non-relational side: hotel reviews and search-event logs.
FROM mongo:7
ENV MONGO_INITDB_DATABASE=hotel_booking
COPY db/mongo/init.js /docker-entrypoint-initdb.d/
HEALTHCHECK --interval=5s --timeout=5s --retries=20 CMD mongosh --quiet --eval "db.adminCommand('ping').ok" || exit 1
