-- One-time instance setup. Safe to run on every container start.
SET NOCOUNT ON;

IF DB_ID(N'$(APP_DB)') IS NULL
BEGIN
    PRINT 'Creating database $(APP_DB)';
    CREATE DATABASE [$(APP_DB)];
END;
GO

-- Read Committed Snapshot cuts reader/writer blocking for an OLTP booking workload.
IF EXISTS (SELECT 1 FROM sys.databases WHERE name = N'$(APP_DB)' AND is_read_committed_snapshot_on = 0)
    ALTER DATABASE [$(APP_DB)] SET READ_COMMITTED_SNAPSHOT ON WITH ROLLBACK IMMEDIATE;
GO

-- Query Store keeps query plans and runtime stats for tuning work.
ALTER DATABASE [$(APP_DB)] SET QUERY_STORE = ON (OPERATION_MODE = READ_WRITE);
GO

-- Separate database the monitoring service writes its samples to.
IF DB_ID(N'DBAMonitor') IS NULL CREATE DATABASE DBAMonitor;
GO

-- Least-privilege login for applications (no sysadmin).
IF SUSER_ID(N'app_user') IS NULL
    CREATE LOGIN app_user WITH PASSWORD = N'$(APP_PASSWORD)', CHECK_POLICY = OFF;
GO
USE [$(APP_DB)];
IF USER_ID(N'app_user') IS NULL
BEGIN
    CREATE USER app_user FOR LOGIN app_user;
    ALTER ROLE db_datareader ADD MEMBER app_user;
    ALTER ROLE db_datawriter ADD MEMBER app_user;
    GRANT EXECUTE TO app_user;
END;
GO
