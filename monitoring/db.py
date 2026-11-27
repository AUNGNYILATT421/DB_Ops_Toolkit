"""Connection helper shared by the monitor, dashboard and load generator."""
import os

import pymssql


def connect(database: str = "master", autocommit: bool = True):
    conn = pymssql.connect(
        server=os.getenv("MSSQL_HOST", "localhost"),
        port=int(os.getenv("MSSQL_PORT", "1433")),
        user=os.getenv("MSSQL_USER", "sa"),
        password=os.getenv("MSSQL_SA_PASSWORD", "DbOps!Passw0rd"),
        database=database,
        login_timeout=10,
    )
    conn.autocommit(autocommit)
    return conn
