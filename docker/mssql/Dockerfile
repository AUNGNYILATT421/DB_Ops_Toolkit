# Developer-ready SQL Server image.
# On first start it creates the HotelBooking database and a least-privilege app login.
# Schema changes are applied by Flyway (see docker-compose.yml), never baked into the image.
ARG MSSQL_TAG=2022-latest
FROM mcr.microsoft.com/mssql/server:${MSSQL_TAG}

ENV ACCEPT_EULA=Y \
    MSSQL_PID=Developer \
    MSSQL_AGENT_ENABLED=true \
    APP_DB=HotelBooking

USER root
RUN mkdir -p /opt/dbops/shared /var/opt/mssql/backup && chown -R mssql /opt/dbops /var/opt/mssql/backup
COPY --chown=mssql:root docker/mssql/entrypoint.sh docker/mssql/healthcheck.sh docker/mssql/init.sql /opt/dbops/
COPY --chown=mssql:root db/mssql/seed/ /opt/dbops/seed/
COPY --chown=mssql:root tuning/ /opt/dbops/tuning/
COPY --chown=mssql:root tests/sql/ /opt/dbops/tests/
RUN chmod +x /opt/dbops/*.sh
USER mssql

HEALTHCHECK --interval=10s --timeout=5s --start-period=60s --retries=12 CMD /opt/dbops/healthcheck.sh

ENTRYPOINT ["/opt/dbops/entrypoint.sh"]
