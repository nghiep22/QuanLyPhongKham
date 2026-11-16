/*
================================================================================
 HỆ THỐNG QUẢN LÝ PHÒNG KHÁM TƯ NHÂN - MICROSOFT SQL SERVER
 Phiên bản       : 1.0
 Yêu cầu         : Microsoft SQL Server 2019+ (khuyến nghị SQL Server 2022)
 Múi giờ         : Lưu thời điểm tuyệt đối bằng UTC (datetime2); chi nhánh dùng
                   Windows time-zone name, ví dụ: 'SE Asia Standard Time'.
 Cách chạy       : Mở file bằng SSMS/Azure Data Studio hoặc:
                   sqlcmd -S <server> -E -i quan_ly_phong_kham.sql -b

 QUY ƯỚC AN TOÀN
 - Backend nên chỉ được EXECUTE các stored procedure nghiệp vụ, không cấp quyền
   INSERT/UPDATE/DELETE trực tiếp trên bảng.
 - Mỗi procedure công khai tự quản lý transaction; không gọi khi đang có một
   transaction nghiệp vụ khác chưa hoàn tất.
 - Backend phải xác thực người dùng trước khi truyền @actor_user_id. request id
   có thể đặt bằng: EXEC sys.sp_set_session_context N'request_id', N'<uuid>'.
 - Không tạo sẵn tài khoản/quyền đăng nhập admin vì file không được chứa mật khẩu.
================================================================================
*/

SET NOCOUNT ON;
SET XACT_ABORT ON;
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
SET ANSI_PADDING ON;
SET ANSI_WARNINGS ON;
SET CONCAT_NULL_YIELDS_NULL ON;
SET ARITHABORT ON;
SET NUMERIC_ROUNDABORT OFF;
GO

IF DB_ID(N'PrivateClinicManagement') IS NULL
BEGIN
    EXEC(N'CREATE DATABASE [PrivateClinicManagement]
           COLLATE Vietnamese_100_CI_AI_SC_UTF8;');
END;
GO

USE [PrivateClinicManagement];
GO

/*=============================================================================
  1. DANH MỤC CƠ SỞ, PHÒNG, CHUYÊN KHOA VÀ DỊCH VỤ
=============================================================================*/

IF OBJECT_ID(N'dbo.branches', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.branches
    (
        branch_id                     bigint IDENTITY(1,1) NOT NULL,
        public_id                     uniqueidentifier NOT NULL CONSTRAINT DF_branches_public_id DEFAULT NEWSEQUENTIALID(),
        branch_code                   varchar(20) NOT NULL,
        branch_name                   nvarchar(200) NOT NULL,
        medical_license_no            nvarchar(100) NULL,
        phone                         varchar(20) NULL,
        email                         varchar(254) NULL,
        address_line                  nvarchar(300) NOT NULL,
        ward                          nvarchar(100) NULL,
        district                      nvarchar(100) NULL,
        province                      nvarchar(100) NULL,
        timezone_name                 sysname NOT NULL
            CONSTRAINT DF_branches_timezone DEFAULT N'SE Asia Standard Time',
        booking_horizon_days          smallint NOT NULL
            CONSTRAINT DF_branches_horizon DEFAULT (60),
        online_hold_minutes           smallint NOT NULL
            CONSTRAINT DF_branches_hold DEFAULT (15),
        cancellation_deadline_minutes int NOT NULL
            CONSTRAINT DF_branches_cancel_deadline DEFAULT (120),
        check_in_early_minutes        smallint NOT NULL
            CONSTRAINT DF_branches_check_in_early DEFAULT (120),
        check_in_late_minutes         smallint NOT NULL
            CONSTRAINT DF_branches_check_in_late DEFAULT (180),
        walk_in_max_wait_minutes      smallint NOT NULL
            CONSTRAINT DF_branches_walk_in_max_wait DEFAULT (45),
        is_active                     bit NOT NULL CONSTRAINT DF_branches_active DEFAULT (1),
        created_at_utc                datetime2(3) NOT NULL
            CONSTRAINT DF_branches_created DEFAULT SYSUTCDATETIME(),
        updated_at_utc                datetime2(3) NOT NULL
            CONSTRAINT DF_branches_updated DEFAULT SYSUTCDATETIME(),
        row_ver                       rowversion NOT NULL,
        CONSTRAINT PK_branches PRIMARY KEY CLUSTERED (branch_id),
        CONSTRAINT UQ_branches_public_id UNIQUE (public_id),
        CONSTRAINT UQ_branches_code UNIQUE (branch_code),
        CONSTRAINT CK_branches_horizon CHECK (booking_horizon_days BETWEEN 1 AND 365),
        CONSTRAINT CK_branches_hold CHECK (online_hold_minutes BETWEEN 1 AND 120),
        CONSTRAINT CK_branches_cancel CHECK (cancellation_deadline_minutes >= 0),
        CONSTRAINT CK_branches_check_in_early CHECK (check_in_early_minutes BETWEEN 0 AND 720),
        CONSTRAINT CK_branches_check_in_late CHECK (check_in_late_minutes BETWEEN 0 AND 1440),
        CONSTRAINT CK_branches_walk_in_max_wait CHECK (walk_in_max_wait_minutes BETWEEN 15 AND 180)
    );
END;
GO

IF COL_LENGTH(N'dbo.branches', N'public_id') IS NULL
    ALTER TABLE dbo.branches ADD public_id uniqueidentifier NULL;
IF EXISTS (SELECT 1 FROM sys.columns WHERE object_id=OBJECT_ID(N'dbo.branches') AND name=N'public_id' AND is_nullable=1)
BEGIN
    EXEC sys.sp_executesql N'UPDATE dbo.branches SET public_id=NEWID() WHERE public_id IS NULL;';
    EXEC sys.sp_executesql N'ALTER TABLE dbo.branches ALTER COLUMN public_id uniqueidentifier NOT NULL;';
END;
IF NOT EXISTS (SELECT 1 FROM sys.default_constraints WHERE parent_object_id=OBJECT_ID(N'dbo.branches') AND name=N'DF_branches_public_id')
    EXEC sys.sp_executesql N'ALTER TABLE dbo.branches ADD CONSTRAINT DF_branches_public_id DEFAULT NEWSEQUENTIALID() FOR public_id;';
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id=OBJECT_ID(N'dbo.branches') AND name=N'UX_branches_public_id')
    EXEC sys.sp_executesql N'CREATE UNIQUE INDEX UX_branches_public_id ON dbo.branches(public_id);';
GO

IF COL_LENGTH(N'dbo.branches', N'check_in_early_minutes') IS NULL
    ALTER TABLE dbo.branches ADD check_in_early_minutes smallint NOT NULL
        CONSTRAINT DF_branches_check_in_early DEFAULT (120) WITH VALUES;
IF COL_LENGTH(N'dbo.branches', N'check_in_late_minutes') IS NULL
    ALTER TABLE dbo.branches ADD check_in_late_minutes smallint NOT NULL
        CONSTRAINT DF_branches_check_in_late DEFAULT (180) WITH VALUES;
IF COL_LENGTH(N'dbo.branches', N'walk_in_max_wait_minutes') IS NULL
    ALTER TABLE dbo.branches ADD walk_in_max_wait_minutes smallint NOT NULL
        CONSTRAINT DF_branches_walk_in_max_wait DEFAULT (45) WITH VALUES;
IF NOT EXISTS (SELECT 1 FROM sys.check_constraints WHERE parent_object_id=OBJECT_ID(N'dbo.branches') AND name=N'CK_branches_check_in_early')
    EXEC sys.sp_executesql N'ALTER TABLE dbo.branches ADD CONSTRAINT CK_branches_check_in_early CHECK (check_in_early_minutes BETWEEN 0 AND 720);';
IF NOT EXISTS (SELECT 1 FROM sys.check_constraints WHERE parent_object_id=OBJECT_ID(N'dbo.branches') AND name=N'CK_branches_check_in_late')
    EXEC sys.sp_executesql N'ALTER TABLE dbo.branches ADD CONSTRAINT CK_branches_check_in_late CHECK (check_in_late_minutes BETWEEN 0 AND 1440);';
IF NOT EXISTS (SELECT 1 FROM sys.check_constraints WHERE parent_object_id=OBJECT_ID(N'dbo.branches') AND name=N'CK_branches_walk_in_max_wait')
    EXEC sys.sp_executesql N'ALTER TABLE dbo.branches ADD CONSTRAINT CK_branches_walk_in_max_wait CHECK (walk_in_max_wait_minutes BETWEEN 15 AND 180);';
GO

IF OBJECT_ID(N'dbo.rooms', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.rooms
    (
        room_id          bigint IDENTITY(1,1) NOT NULL,
        public_id        uniqueidentifier NOT NULL CONSTRAINT DF_rooms_public_id DEFAULT NEWSEQUENTIALID(),
        branch_id        bigint NOT NULL,
        room_code        varchar(30) NOT NULL,
        room_name        nvarchar(150) NOT NULL,
        room_type        varchar(30) NOT NULL,
        floor_no         smallint NULL,
        capacity         smallint NOT NULL CONSTRAINT DF_rooms_capacity DEFAULT (1),
        is_active        bit NOT NULL CONSTRAINT DF_rooms_active DEFAULT (1),
        created_at_utc   datetime2(3) NOT NULL CONSTRAINT DF_rooms_created DEFAULT SYSUTCDATETIME(),
        updated_at_utc   datetime2(3) NOT NULL CONSTRAINT DF_rooms_updated DEFAULT SYSUTCDATETIME(),
        row_ver          rowversion NOT NULL,
        CONSTRAINT PK_rooms PRIMARY KEY CLUSTERED (room_id),
        CONSTRAINT UQ_rooms_public_id UNIQUE (public_id),
        CONSTRAINT FK_rooms_branch FOREIGN KEY (branch_id) REFERENCES dbo.branches(branch_id),
        CONSTRAINT UQ_rooms_branch_code UNIQUE (branch_id, room_code),
        CONSTRAINT CK_rooms_type CHECK (room_type IN
            ('CONSULTATION','PROCEDURE','LAB','IMAGING','PHARMACY','OTHER')),
        CONSTRAINT CK_rooms_capacity CHECK (capacity > 0)
    );
END;
GO

IF COL_LENGTH(N'dbo.rooms', N'public_id') IS NULL
    ALTER TABLE dbo.rooms ADD public_id uniqueidentifier NULL;
IF EXISTS (SELECT 1 FROM sys.columns WHERE object_id=OBJECT_ID(N'dbo.rooms') AND name=N'public_id' AND is_nullable=1)
BEGIN
    EXEC sys.sp_executesql N'UPDATE dbo.rooms SET public_id=NEWID() WHERE public_id IS NULL;';
    EXEC sys.sp_executesql N'ALTER TABLE dbo.rooms ALTER COLUMN public_id uniqueidentifier NOT NULL;';
END;
IF NOT EXISTS (SELECT 1 FROM sys.default_constraints WHERE parent_object_id=OBJECT_ID(N'dbo.rooms') AND name=N'DF_rooms_public_id')
    EXEC sys.sp_executesql N'ALTER TABLE dbo.rooms ADD CONSTRAINT DF_rooms_public_id DEFAULT NEWSEQUENTIALID() FOR public_id;';
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id=OBJECT_ID(N'dbo.rooms') AND name=N'UX_rooms_public_id')
    EXEC sys.sp_executesql N'CREATE UNIQUE INDEX UX_rooms_public_id ON dbo.rooms(public_id);';
GO

IF OBJECT_ID(N'dbo.specialties', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.specialties
    (
        specialty_id     bigint IDENTITY(1,1) NOT NULL,
        public_id         uniqueidentifier NOT NULL CONSTRAINT DF_specialties_public_id DEFAULT NEWSEQUENTIALID(),
        specialty_code   varchar(30) NOT NULL,
        specialty_name   nvarchar(150) NOT NULL,
        description      nvarchar(1000) NULL,
        is_active        bit NOT NULL CONSTRAINT DF_specialties_active DEFAULT (1),
        created_at_utc   datetime2(3) NOT NULL CONSTRAINT DF_specialties_created DEFAULT SYSUTCDATETIME(),
        CONSTRAINT PK_specialties PRIMARY KEY CLUSTERED (specialty_id),
        CONSTRAINT UQ_specialties_public_id UNIQUE (public_id),
        CONSTRAINT UQ_specialties_code UNIQUE (specialty_code),
        CONSTRAINT UQ_specialties_name UNIQUE (specialty_name)
    );
END;
GO

IF COL_LENGTH(N'dbo.specialties', N'public_id') IS NULL
    ALTER TABLE dbo.specialties ADD public_id uniqueidentifier NULL;
IF EXISTS (SELECT 1 FROM sys.columns WHERE object_id=OBJECT_ID(N'dbo.specialties') AND name=N'public_id' AND is_nullable=1)
BEGIN
    EXEC sys.sp_executesql N'UPDATE dbo.specialties SET public_id=NEWID() WHERE public_id IS NULL;';
    EXEC sys.sp_executesql N'ALTER TABLE dbo.specialties ALTER COLUMN public_id uniqueidentifier NOT NULL;';
END;
IF NOT EXISTS (SELECT 1 FROM sys.default_constraints WHERE parent_object_id=OBJECT_ID(N'dbo.specialties') AND name=N'DF_specialties_public_id')
    EXEC sys.sp_executesql N'ALTER TABLE dbo.specialties ADD CONSTRAINT DF_specialties_public_id DEFAULT NEWSEQUENTIALID() FOR public_id;';
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id=OBJECT_ID(N'dbo.specialties') AND name=N'UX_specialties_public_id')
    EXEC sys.sp_executesql N'CREATE UNIQUE INDEX UX_specialties_public_id ON dbo.specialties(public_id);';
IF COL_LENGTH(N'dbo.specialties', N'row_ver') IS NULL
    ALTER TABLE dbo.specialties ADD row_ver rowversion;
GO

IF OBJECT_ID(N'dbo.service_categories', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.service_categories
    (
        service_category_id bigint IDENTITY(1,1) NOT NULL,
        public_id            uniqueidentifier NOT NULL CONSTRAINT DF_service_categories_public_id DEFAULT NEWSEQUENTIALID(),
        category_code       varchar(30) NOT NULL,
        category_name       nvarchar(150) NOT NULL,
        display_order       int NOT NULL CONSTRAINT DF_service_categories_order DEFAULT (0),
        is_active           bit NOT NULL CONSTRAINT DF_service_categories_active DEFAULT (1),
        CONSTRAINT PK_service_categories PRIMARY KEY CLUSTERED (service_category_id),
        CONSTRAINT UQ_service_categories_public_id UNIQUE (public_id),
        CONSTRAINT UQ_service_categories_code UNIQUE (category_code)
    );
END;
GO

IF COL_LENGTH(N'dbo.service_categories', N'public_id') IS NULL
    ALTER TABLE dbo.service_categories ADD public_id uniqueidentifier NULL;
IF EXISTS (SELECT 1 FROM sys.columns WHERE object_id=OBJECT_ID(N'dbo.service_categories') AND name=N'public_id' AND is_nullable=1)
BEGIN
    EXEC sys.sp_executesql N'UPDATE dbo.service_categories SET public_id=NEWID() WHERE public_id IS NULL;';
    EXEC sys.sp_executesql N'ALTER TABLE dbo.service_categories ALTER COLUMN public_id uniqueidentifier NOT NULL;';
END;
IF NOT EXISTS (SELECT 1 FROM sys.default_constraints WHERE parent_object_id=OBJECT_ID(N'dbo.service_categories') AND name=N'DF_service_categories_public_id')
    EXEC sys.sp_executesql N'ALTER TABLE dbo.service_categories ADD CONSTRAINT DF_service_categories_public_id DEFAULT NEWSEQUENTIALID() FOR public_id;';
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id=OBJECT_ID(N'dbo.service_categories') AND name=N'UX_service_categories_public_id')
    EXEC sys.sp_executesql N'CREATE UNIQUE INDEX UX_service_categories_public_id ON dbo.service_categories(public_id);';
IF COL_LENGTH(N'dbo.service_categories', N'row_ver') IS NULL
    ALTER TABLE dbo.service_categories ADD row_ver rowversion;
GO

IF OBJECT_ID(N'dbo.services', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.services
    (
        service_id             bigint IDENTITY(1,1) NOT NULL,
        public_id              uniqueidentifier NOT NULL CONSTRAINT DF_services_public_id DEFAULT NEWSEQUENTIALID(),
        service_category_id    bigint NOT NULL,
        specialty_id           bigint NULL,
        service_code           varchar(30) NOT NULL,
        service_name           nvarchar(200) NOT NULL,
        service_type           varchar(30) NOT NULL,
        default_duration_min   smallint NOT NULL,
        current_price          decimal(19,2) NOT NULL,
        requires_doctor        bit NOT NULL CONSTRAINT DF_services_doctor DEFAULT (1),
        result_schema_json     nvarchar(max) NULL,
        is_active              bit NOT NULL CONSTRAINT DF_services_active DEFAULT (1),
        created_at_utc         datetime2(3) NOT NULL CONSTRAINT DF_services_created DEFAULT SYSUTCDATETIME(),
        updated_at_utc         datetime2(3) NOT NULL CONSTRAINT DF_services_updated DEFAULT SYSUTCDATETIME(),
        row_ver                rowversion NOT NULL,
        CONSTRAINT PK_services PRIMARY KEY CLUSTERED (service_id),
        CONSTRAINT UQ_services_public_id UNIQUE (public_id),
        CONSTRAINT FK_services_category FOREIGN KEY (service_category_id)
            REFERENCES dbo.service_categories(service_category_id),
        CONSTRAINT FK_services_specialty FOREIGN KEY (specialty_id)
            REFERENCES dbo.specialties(specialty_id),
        CONSTRAINT UQ_services_code UNIQUE (service_code),
        CONSTRAINT CK_services_type CHECK (service_type IN
            ('CONSULTATION','LAB','IMAGING','PROCEDURE','VACCINATION','OTHER')),
        CONSTRAINT CK_services_duration CHECK (default_duration_min BETWEEN 5 AND 480),
        CONSTRAINT CK_services_price CHECK (current_price >= 0),
        CONSTRAINT CK_services_result_json CHECK
            (result_schema_json IS NULL OR ISJSON(result_schema_json) = 1)
    );
END;
GO

IF COL_LENGTH(N'dbo.services', N'public_id') IS NULL
    ALTER TABLE dbo.services ADD public_id uniqueidentifier NULL;
IF EXISTS (SELECT 1 FROM sys.columns WHERE object_id=OBJECT_ID(N'dbo.services') AND name=N'public_id' AND is_nullable=1)
BEGIN
    EXEC sys.sp_executesql N'UPDATE dbo.services SET public_id=NEWID() WHERE public_id IS NULL;';
    EXEC sys.sp_executesql N'ALTER TABLE dbo.services ALTER COLUMN public_id uniqueidentifier NOT NULL;';
END;
IF NOT EXISTS (SELECT 1 FROM sys.default_constraints WHERE parent_object_id=OBJECT_ID(N'dbo.services') AND name=N'DF_services_public_id')
    EXEC sys.sp_executesql N'ALTER TABLE dbo.services ADD CONSTRAINT DF_services_public_id DEFAULT NEWSEQUENTIALID() FOR public_id;';
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id=OBJECT_ID(N'dbo.services') AND name=N'UX_services_public_id')
    EXEC sys.sp_executesql N'CREATE UNIQUE INDEX UX_services_public_id ON dbo.services(public_id);';
GO

IF OBJECT_ID(N'dbo.service_branch_prices', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.service_branch_prices
    (
        service_branch_price_id bigint IDENTITY(1,1) NOT NULL,
        public_id                uniqueidentifier NOT NULL CONSTRAINT DF_service_branch_prices_public_id DEFAULT NEWSEQUENTIALID(),
        branch_id                bigint NOT NULL,
        service_id               bigint NOT NULL,
        price_amount             decimal(19,2) NOT NULL,
        currency_code            char(3) NOT NULL CONSTRAINT DF_service_branch_prices_currency DEFAULT ('VND'),
        effective_from           date NOT NULL,
        effective_to             date NULL,
        is_available             bit NOT NULL CONSTRAINT DF_service_branch_prices_available DEFAULT (1),
        created_by_user_id       bigint NULL,
        created_at_utc           datetime2(3) NOT NULL CONSTRAINT DF_service_branch_prices_created DEFAULT SYSUTCDATETIME(),
        row_ver                  rowversion NOT NULL,
        CONSTRAINT PK_service_branch_prices PRIMARY KEY CLUSTERED (service_branch_price_id),
        CONSTRAINT UQ_service_branch_prices_public_id UNIQUE (public_id),
        CONSTRAINT UQ_service_branch_prices_start UNIQUE (branch_id, service_id, effective_from),
        CONSTRAINT FK_service_branch_prices_branch FOREIGN KEY (branch_id) REFERENCES dbo.branches(branch_id),
        CONSTRAINT FK_service_branch_prices_service FOREIGN KEY (service_id) REFERENCES dbo.services(service_id),
        CONSTRAINT CK_service_branch_prices_amount CHECK (price_amount >= 0),
        CONSTRAINT CK_service_branch_prices_currency CHECK (currency_code = 'VND'),
        CONSTRAINT CK_service_branch_prices_period CHECK (effective_to IS NULL OR effective_to >= effective_from)
    );
    CREATE INDEX IX_service_branch_prices_current
        ON dbo.service_branch_prices(branch_id, service_id, effective_from, effective_to)
        INCLUDE (price_amount, currency_code, is_available);
END;
GO

/*=============================================================================
  2. TÀI KHOẢN, RBAC VÀ NHÂN SỰ
=============================================================================*/

IF OBJECT_ID(N'dbo.roles', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.roles
    (
        role_id          bigint IDENTITY(1,1) NOT NULL,
        role_code        varchar(50) NOT NULL,
        role_name        nvarchar(150) NOT NULL,
        description      nvarchar(500) NULL,
        is_system        bit NOT NULL CONSTRAINT DF_roles_system DEFAULT (0),
        is_active        bit NOT NULL CONSTRAINT DF_roles_active DEFAULT (1),
        created_at_utc   datetime2(3) NOT NULL CONSTRAINT DF_roles_created DEFAULT SYSUTCDATETIME(),
        CONSTRAINT PK_roles PRIMARY KEY CLUSTERED (role_id),
        CONSTRAINT UQ_roles_code UNIQUE (role_code)
    );
END;
GO

IF OBJECT_ID(N'dbo.permissions', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.permissions
    (
        permission_id    bigint IDENTITY(1,1) NOT NULL,
        permission_code  varchar(80) NOT NULL,
        permission_name  nvarchar(200) NOT NULL,
        module_code      varchar(40) NOT NULL,
        description      nvarchar(500) NULL,
        CONSTRAINT PK_permissions PRIMARY KEY CLUSTERED (permission_id),
        CONSTRAINT UQ_permissions_code UNIQUE (permission_code)
    );
END;
GO

IF OBJECT_ID(N'dbo.users', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.users
    (
        user_id              bigint IDENTITY(1,1) NOT NULL,
        public_id            uniqueidentifier NOT NULL CONSTRAINT DF_users_public_id DEFAULT NEWSEQUENTIALID(),
        username             nvarchar(80) NOT NULL,
        email                varchar(254) NULL,
        phone                varchar(20) NULL,
        password_hash        varchar(255) NOT NULL,
        display_name         nvarchar(200) NOT NULL,
        status               varchar(20) NOT NULL CONSTRAINT DF_users_status DEFAULT ('ACTIVE'),
        failed_login_count   smallint NOT NULL CONSTRAINT DF_users_failed DEFAULT (0),
        locked_until_utc     datetime2(3) NULL,
        password_changed_utc datetime2(3) NOT NULL CONSTRAINT DF_users_password_changed DEFAULT SYSUTCDATETIME(),
        last_login_at_utc    datetime2(3) NULL,
        mfa_enabled          bit NOT NULL CONSTRAINT DF_users_mfa DEFAULT (0),
        token_version        int NOT NULL CONSTRAINT DF_users_token_version DEFAULT (1),
        created_at_utc       datetime2(3) NOT NULL CONSTRAINT DF_users_created DEFAULT SYSUTCDATETIME(),
        updated_at_utc       datetime2(3) NOT NULL CONSTRAINT DF_users_updated DEFAULT SYSUTCDATETIME(),
        deleted_at_utc       datetime2(3) NULL,
        username_normalized  AS CONVERT(nvarchar(80), LOWER(LTRIM(RTRIM(username)))) PERSISTED,
        email_normalized     AS CONVERT(varchar(254), LOWER(LTRIM(RTRIM(email)))) PERSISTED,
        phone_normalized     AS CONVERT(varchar(20), REPLACE(REPLACE(REPLACE(LTRIM(RTRIM(phone)), ' ', ''), '-', ''), '.', '')) PERSISTED,
        row_ver              rowversion NOT NULL,
        CONSTRAINT PK_users PRIMARY KEY CLUSTERED (user_id),
        CONSTRAINT CK_users_status CHECK (status IN ('ACTIVE','LOCKED','DISABLED','PENDING')),
        CONSTRAINT CK_users_failed CHECK (failed_login_count >= 0),
        CONSTRAINT CK_users_token_version CHECK (token_version > 0),
        CONSTRAINT CK_users_deleted CHECK
            ((status = 'DISABLED') OR deleted_at_utc IS NULL),
        CONSTRAINT CK_users_email_not_blank CHECK (email IS NULL OR LEN(LTRIM(RTRIM(email))) > 0),
        CONSTRAINT CK_users_phone_not_blank CHECK (phone IS NULL OR LEN(LTRIM(RTRIM(phone))) > 0)
    );
END;
GO

IF COL_LENGTH(N'dbo.users', N'public_id') IS NULL
    ALTER TABLE dbo.users ADD public_id uniqueidentifier NULL;
IF EXISTS (SELECT 1 FROM sys.columns WHERE object_id=OBJECT_ID(N'dbo.users') AND name=N'public_id' AND is_nullable=1)
BEGIN
    EXEC sys.sp_executesql N'UPDATE dbo.users SET public_id = NEWID() WHERE public_id IS NULL;';
    EXEC sys.sp_executesql N'ALTER TABLE dbo.users ALTER COLUMN public_id uniqueidentifier NOT NULL;';
END;
IF NOT EXISTS (SELECT 1 FROM sys.default_constraints WHERE parent_object_id=OBJECT_ID(N'dbo.users') AND name=N'DF_users_public_id')
    EXEC sys.sp_executesql N'ALTER TABLE dbo.users ADD CONSTRAINT DF_users_public_id DEFAULT NEWSEQUENTIALID() FOR public_id;';
IF COL_LENGTH(N'dbo.users', N'token_version') IS NULL
    ALTER TABLE dbo.users ADD token_version int NOT NULL CONSTRAINT DF_users_token_version DEFAULT (1) WITH VALUES;
IF NOT EXISTS (SELECT 1 FROM sys.check_constraints WHERE parent_object_id=OBJECT_ID(N'dbo.users') AND name=N'CK_users_token_version')
    EXEC sys.sp_executesql N'ALTER TABLE dbo.users ADD CONSTRAINT CK_users_token_version CHECK (token_version > 0);';
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id=OBJECT_ID(N'dbo.users') AND name=N'UX_users_public_id')
    EXEC sys.sp_executesql N'CREATE UNIQUE INDEX UX_users_public_id ON dbo.users(public_id);';
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'dbo.users') AND name = N'UX_users_username')
    CREATE UNIQUE INDEX UX_users_username ON dbo.users(username_normalized);
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'dbo.users') AND name = N'UX_users_email')
    CREATE UNIQUE INDEX UX_users_email ON dbo.users(email_normalized) WHERE email IS NOT NULL;
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'dbo.users') AND name = N'UX_users_phone')
    CREATE UNIQUE INDEX UX_users_phone ON dbo.users(phone_normalized) WHERE phone IS NOT NULL;
GO

IF NOT EXISTS
   (SELECT 1 FROM sys.foreign_keys WHERE parent_object_id=OBJECT_ID(N'dbo.service_branch_prices')
    AND name=N'FK_service_branch_prices_creator')
    ALTER TABLE dbo.service_branch_prices ADD CONSTRAINT FK_service_branch_prices_creator
        FOREIGN KEY (created_by_user_id) REFERENCES dbo.users(user_id);
GO

IF OBJECT_ID(N'dbo.user_sessions', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.user_sessions
    (
        session_id          uniqueidentifier NOT NULL CONSTRAINT DF_user_sessions_id DEFAULT NEWSEQUENTIALID(),
        user_id             bigint NOT NULL,
        refresh_token_hash  binary(32) NOT NULL,
        device_info         nvarchar(500) NULL,
        ip_address          varchar(45) NULL,
        issued_at_utc       datetime2(3) NOT NULL CONSTRAINT DF_user_sessions_issued DEFAULT SYSUTCDATETIME(),
        expires_at_utc      datetime2(3) NOT NULL,
        revoked_at_utc      datetime2(3) NULL,
        replaced_by_id      uniqueidentifier NULL,
        revocation_reason   varchar(30) NULL,
        last_used_at_utc    datetime2(3) NULL,
        token_version_snapshot int NOT NULL CONSTRAINT DF_user_sessions_token_version DEFAULT (1),
        CONSTRAINT PK_user_sessions PRIMARY KEY CLUSTERED (session_id),
        CONSTRAINT FK_user_sessions_user FOREIGN KEY (user_id) REFERENCES dbo.users(user_id),
        CONSTRAINT FK_user_sessions_replaced FOREIGN KEY (replaced_by_id) REFERENCES dbo.user_sessions(session_id),
        CONSTRAINT UQ_user_sessions_token UNIQUE (refresh_token_hash),
        CONSTRAINT CK_user_sessions_expiry CHECK (expires_at_utc > issued_at_utc)
    );
END;
GO

IF COL_LENGTH(N'dbo.user_sessions', N'revocation_reason') IS NULL
    ALTER TABLE dbo.user_sessions ADD revocation_reason varchar(30) NULL;
IF COL_LENGTH(N'dbo.user_sessions', N'last_used_at_utc') IS NULL
    ALTER TABLE dbo.user_sessions ADD last_used_at_utc datetime2(3) NULL;
IF COL_LENGTH(N'dbo.user_sessions', N'token_version_snapshot') IS NULL
    ALTER TABLE dbo.user_sessions ADD token_version_snapshot int NOT NULL
        CONSTRAINT DF_user_sessions_token_version DEFAULT (1) WITH VALUES;
IF NOT EXISTS (SELECT 1 FROM sys.check_constraints WHERE parent_object_id=OBJECT_ID(N'dbo.user_sessions') AND name=N'CK_user_sessions_revocation_reason')
    EXEC sys.sp_executesql N'ALTER TABLE dbo.user_sessions ADD CONSTRAINT CK_user_sessions_revocation_reason CHECK
        (revocation_reason IS NULL OR revocation_reason IN (''ROTATED'',''LOGOUT'',''LOGOUT_ALL'',''REUSE_DETECTED'',''EXPIRED'',''ACCOUNT_CHANGED''));';
GO

IF OBJECT_ID(N'dbo.password_reset_challenges', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.password_reset_challenges
    (
        password_reset_challenge_id uniqueidentifier NOT NULL
            CONSTRAINT DF_password_reset_challenges_id DEFAULT NEWSEQUENTIALID(),
        user_id              bigint NOT NULL,
        token_hash           binary(32) NOT NULL,
        requested_ip         varchar(45) NULL,
        expires_at_utc       datetime2(3) NOT NULL,
        consumed_at_utc      datetime2(3) NULL,
        revoked_at_utc       datetime2(3) NULL,
        revocation_reason    varchar(30) NULL,
        created_at_utc       datetime2(3) NOT NULL
            CONSTRAINT DF_password_reset_challenges_created DEFAULT SYSUTCDATETIME(),
        CONSTRAINT PK_password_reset_challenges PRIMARY KEY CLUSTERED (password_reset_challenge_id),
        CONSTRAINT FK_password_reset_challenges_user FOREIGN KEY (user_id) REFERENCES dbo.users(user_id),
        CONSTRAINT UQ_password_reset_challenges_token UNIQUE (token_hash),
        CONSTRAINT CK_password_reset_challenges_expiry CHECK (expires_at_utc > created_at_utc),
        CONSTRAINT CK_password_reset_challenges_terminal CHECK
            (consumed_at_utc IS NULL OR revoked_at_utc IS NULL),
        CONSTRAINT CK_password_reset_challenges_revocation CHECK
            (revocation_reason IS NULL OR revocation_reason IN ('REQUEST_REPLACED','DELIVERY_FAILED','PASSWORD_CHANGED'))
    );
END;
GO

IF OBJECT_ID(N'dbo.patient_registration_challenges', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.patient_registration_challenges
    (
        registration_challenge_id uniqueidentifier NOT NULL,
        idempotency_key            uniqueidentifier NOT NULL,
        request_hash               binary(32) NOT NULL,
        branch_id                  bigint NOT NULL,
        username                   nvarchar(80) NOT NULL,
        contact_channel            varchar(10) NOT NULL,
        contact_value              varchar(254) NOT NULL,
        contact_normalized         varchar(254) NOT NULL,
        password_hash              varchar(255) NOT NULL,
        full_name                  nvarchar(200) NOT NULL,
        date_of_birth              date NOT NULL,
        gender                     varchar(10) NOT NULL,
        otp_hash                   binary(32) NOT NULL,
        attempt_count              smallint NOT NULL CONSTRAINT DF_patient_registration_attempts DEFAULT (0),
        max_attempts               smallint NOT NULL,
        requested_ip               varchar(45) NULL,
        expires_at_utc             datetime2(3) NOT NULL,
        consumed_at_utc            datetime2(3) NULL,
        revoked_at_utc             datetime2(3) NULL,
        revocation_reason          varchar(30) NULL,
        created_at_utc             datetime2(3) NOT NULL
            CONSTRAINT DF_patient_registration_created DEFAULT SYSUTCDATETIME(),
        CONSTRAINT PK_patient_registration_challenges PRIMARY KEY CLUSTERED (registration_challenge_id),
        CONSTRAINT UQ_patient_registration_idempotency UNIQUE (idempotency_key),
        CONSTRAINT FK_patient_registration_branch FOREIGN KEY (branch_id) REFERENCES dbo.branches(branch_id),
        CONSTRAINT CK_patient_registration_channel CHECK (contact_channel IN ('EMAIL','SMS')),
        CONSTRAINT CK_patient_registration_contact CHECK
            (LEN(LTRIM(RTRIM(contact_value)))>0 AND LEN(LTRIM(RTRIM(contact_normalized)))>0
             AND (contact_channel<>'SMS' OR LEN(contact_normalized)<=20)),
        CONSTRAINT CK_patient_registration_gender CHECK (gender IN ('MALE','FEMALE','OTHER')),
        CONSTRAINT CK_patient_registration_attempts CHECK
            (max_attempts BETWEEN 1 AND 10 AND attempt_count BETWEEN 0 AND max_attempts),
        CONSTRAINT CK_patient_registration_expiry CHECK (expires_at_utc>created_at_utc),
        CONSTRAINT CK_patient_registration_terminal CHECK
            (consumed_at_utc IS NULL OR revoked_at_utc IS NULL),
        CONSTRAINT CK_patient_registration_revocation CHECK
            (revocation_reason IS NULL OR revocation_reason IN
                ('REQUEST_REPLACED','DELIVERY_FAILED','TOO_MANY_ATTEMPTS','EXPIRED','CONTACT_UNAVAILABLE'))
    );
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes
               WHERE object_id=OBJECT_ID(N'dbo.patient_registration_challenges')
                 AND name=N'IX_patient_registration_contact_created')
    CREATE INDEX IX_patient_registration_contact_created
    ON dbo.patient_registration_challenges(contact_channel,contact_normalized,created_at_utc DESC)
    INCLUDE (expires_at_utc,consumed_at_utc,revoked_at_utc,revocation_reason);
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id=OBJECT_ID(N'dbo.password_reset_challenges')
               AND name=N'IX_password_reset_challenges_user_created')
    CREATE INDEX IX_password_reset_challenges_user_created
    ON dbo.password_reset_challenges(user_id,created_at_utc DESC)
    INCLUDE (expires_at_utc,consumed_at_utc,revoked_at_utc,revocation_reason);
GO

IF OBJECT_ID(N'dbo.user_roles', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.user_roles
    (
        user_role_id      bigint IDENTITY(1,1) NOT NULL,
        public_id         uniqueidentifier NOT NULL CONSTRAINT DF_user_roles_public_id DEFAULT NEWSEQUENTIALID(),
        user_id           bigint NOT NULL,
        role_id           bigint NOT NULL,
        branch_id         bigint NULL,
        granted_by_user_id bigint NULL,
        granted_at_utc    datetime2(3) NOT NULL CONSTRAINT DF_user_roles_granted DEFAULT SYSUTCDATETIME(),
        valid_from_utc    datetime2(3) NOT NULL CONSTRAINT DF_user_roles_from DEFAULT DATEADD(SECOND,-1,SYSUTCDATETIME()),
        valid_to_utc      datetime2(3) NULL,
        is_active         bit NOT NULL CONSTRAINT DF_user_roles_active DEFAULT (1),
        CONSTRAINT PK_user_roles PRIMARY KEY CLUSTERED (user_role_id),
        CONSTRAINT UQ_user_roles_public_id UNIQUE (public_id),
        CONSTRAINT FK_user_roles_user FOREIGN KEY (user_id) REFERENCES dbo.users(user_id),
        CONSTRAINT FK_user_roles_role FOREIGN KEY (role_id) REFERENCES dbo.roles(role_id),
        CONSTRAINT FK_user_roles_branch FOREIGN KEY (branch_id) REFERENCES dbo.branches(branch_id),
        CONSTRAINT FK_user_roles_granter FOREIGN KEY (granted_by_user_id) REFERENCES dbo.users(user_id),
        CONSTRAINT CK_user_roles_valid CHECK (valid_to_utc IS NULL OR valid_to_utc > valid_from_utc)
    );
END;
GO

-- Immediate grants become visible on the next statement even if the Windows clock
-- moves slightly backwards between SYSUTCDATETIME() calls. Scheduled grants pass
-- an explicit valid_from_utc and are unaffected.
IF EXISTS (SELECT 1 FROM sys.default_constraints
    WHERE parent_object_id=OBJECT_ID(N'dbo.user_roles') AND name=N'DF_user_roles_from'
      AND definition NOT LIKE '%dateadd%')
BEGIN
    ALTER TABLE dbo.user_roles DROP CONSTRAINT DF_user_roles_from;
    ALTER TABLE dbo.user_roles ADD CONSTRAINT DF_user_roles_from
        DEFAULT DATEADD(SECOND,-1,SYSUTCDATETIME()) FOR valid_from_utc;
END;
GO

IF COL_LENGTH(N'dbo.user_roles', N'public_id') IS NULL
    ALTER TABLE dbo.user_roles ADD public_id uniqueidentifier NULL;
IF EXISTS (SELECT 1 FROM sys.columns WHERE object_id=OBJECT_ID(N'dbo.user_roles') AND name=N'public_id' AND is_nullable=1)
BEGIN
    EXEC sys.sp_executesql N'UPDATE dbo.user_roles SET public_id=NEWID() WHERE public_id IS NULL;';
    EXEC sys.sp_executesql N'ALTER TABLE dbo.user_roles ALTER COLUMN public_id uniqueidentifier NOT NULL;';
END;
IF NOT EXISTS (SELECT 1 FROM sys.default_constraints WHERE parent_object_id=OBJECT_ID(N'dbo.user_roles') AND name=N'DF_user_roles_public_id')
    EXEC sys.sp_executesql N'ALTER TABLE dbo.user_roles ADD CONSTRAINT DF_user_roles_public_id DEFAULT NEWSEQUENTIALID() FOR public_id;';
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id=OBJECT_ID(N'dbo.user_roles') AND name=N'UX_user_roles_public_id')
    EXEC sys.sp_executesql N'CREATE UNIQUE INDEX UX_user_roles_public_id ON dbo.user_roles(public_id);';
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'dbo.user_roles') AND name = N'UX_user_roles_global')
    CREATE UNIQUE INDEX UX_user_roles_global ON dbo.user_roles(user_id, role_id)
    WHERE branch_id IS NULL AND is_active = 1;
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'dbo.user_roles') AND name = N'UX_user_roles_branch')
    CREATE UNIQUE INDEX UX_user_roles_branch ON dbo.user_roles(user_id, role_id, branch_id)
    WHERE branch_id IS NOT NULL AND is_active = 1;
GO

IF OBJECT_ID(N'dbo.role_permissions', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.role_permissions
    (
        role_id          bigint NOT NULL,
        permission_id    bigint NOT NULL,
        granted_at_utc   datetime2(3) NOT NULL CONSTRAINT DF_role_permissions_granted DEFAULT SYSUTCDATETIME(),
        CONSTRAINT PK_role_permissions PRIMARY KEY CLUSTERED (role_id, permission_id),
        CONSTRAINT FK_role_permissions_role FOREIGN KEY (role_id) REFERENCES dbo.roles(role_id),
        CONSTRAINT FK_role_permissions_permission FOREIGN KEY (permission_id) REFERENCES dbo.permissions(permission_id)
    );
END;
GO

IF OBJECT_ID(N'dbo.employees', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.employees
    (
        employee_id        bigint IDENTITY(1,1) NOT NULL,
        public_id           uniqueidentifier NOT NULL CONSTRAINT DF_employees_public_id DEFAULT NEWSEQUENTIALID(),
        user_id            bigint NULL,
        primary_branch_id  bigint NOT NULL,
        employee_code      varchar(30) NOT NULL,
        employee_type      varchar(30) NOT NULL,
        full_name          nvarchar(200) NOT NULL,
        date_of_birth      date NULL,
        gender             varchar(10) NULL,
        phone              varchar(20) NULL,
        email              varchar(254) NULL,
        address_line       nvarchar(300) NULL,
        hire_date          date NOT NULL,
        employment_status  varchar(20) NOT NULL CONSTRAINT DF_employees_status DEFAULT ('ACTIVE'),
        termination_date   date NULL,
        is_active          bit NOT NULL CONSTRAINT DF_employees_active DEFAULT (1),
        created_at_utc     datetime2(3) NOT NULL CONSTRAINT DF_employees_created DEFAULT SYSUTCDATETIME(),
        updated_at_utc     datetime2(3) NOT NULL CONSTRAINT DF_employees_updated DEFAULT SYSUTCDATETIME(),
        row_ver            rowversion NOT NULL,
        CONSTRAINT PK_employees PRIMARY KEY CLUSTERED (employee_id),
        CONSTRAINT UQ_employees_public_id UNIQUE (public_id),
        CONSTRAINT FK_employees_user FOREIGN KEY (user_id) REFERENCES dbo.users(user_id),
        CONSTRAINT FK_employees_branch FOREIGN KEY (primary_branch_id) REFERENCES dbo.branches(branch_id),
        CONSTRAINT UQ_employees_code UNIQUE (employee_code),
        CONSTRAINT CK_employees_type CHECK (employee_type IN
            ('DOCTOR','NURSE','RECEPTIONIST','PHARMACIST','CASHIER','LAB_TECH','TECHNICIAN','MANAGER','OTHER')),
        CONSTRAINT CK_employees_gender CHECK (gender IS NULL OR gender IN ('MALE','FEMALE','OTHER')),
        CONSTRAINT CK_employees_status CHECK (employment_status IN ('ACTIVE','ON_LEAVE','SUSPENDED','TERMINATED')),
        CONSTRAINT CK_employees_termination CHECK
            ((employment_status = 'TERMINATED' AND termination_date IS NOT NULL) OR employment_status <> 'TERMINATED')
    );
END;
GO

IF COL_LENGTH(N'dbo.employees', N'public_id') IS NULL
    ALTER TABLE dbo.employees ADD public_id uniqueidentifier NULL;
IF EXISTS (SELECT 1 FROM sys.columns WHERE object_id=OBJECT_ID(N'dbo.employees') AND name=N'public_id' AND is_nullable=1)
BEGIN
    EXEC sys.sp_executesql N'UPDATE dbo.employees SET public_id=NEWID() WHERE public_id IS NULL;';
    EXEC sys.sp_executesql N'ALTER TABLE dbo.employees ALTER COLUMN public_id uniqueidentifier NOT NULL;';
END;
IF NOT EXISTS (SELECT 1 FROM sys.default_constraints WHERE parent_object_id=OBJECT_ID(N'dbo.employees') AND name=N'DF_employees_public_id')
    EXEC sys.sp_executesql N'ALTER TABLE dbo.employees ADD CONSTRAINT DF_employees_public_id DEFAULT NEWSEQUENTIALID() FOR public_id;';
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id=OBJECT_ID(N'dbo.employees') AND name=N'UX_employees_public_id')
    EXEC sys.sp_executesql N'CREATE UNIQUE INDEX UX_employees_public_id ON dbo.employees(public_id);';
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'dbo.employees') AND name = N'UX_employees_user')
    CREATE UNIQUE INDEX UX_employees_user ON dbo.employees(user_id) WHERE user_id IS NOT NULL;
GO

IF OBJECT_ID(N'dbo.doctors', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.doctors
    (
        doctor_id               bigint IDENTITY(1,1) NOT NULL,
        public_id               uniqueidentifier NOT NULL CONSTRAINT DF_doctors_public_id DEFAULT NEWSEQUENTIALID(),
        employee_id             bigint NOT NULL,
        medical_license_no      nvarchar(100) NOT NULL,
        license_issued_date     date NULL,
        license_expiry_date     date NULL,
        academic_title          nvarchar(100) NULL,
        biography               nvarchar(max) NULL,
        default_slot_minutes    smallint NOT NULL CONSTRAINT DF_doctors_slot DEFAULT (30),
        accepts_online_booking  bit NOT NULL CONSTRAINT DF_doctors_online DEFAULT (1),
        is_active               bit NOT NULL CONSTRAINT DF_doctors_active DEFAULT (1),
        created_at_utc          datetime2(3) NOT NULL CONSTRAINT DF_doctors_created DEFAULT SYSUTCDATETIME(),
        updated_at_utc          datetime2(3) NOT NULL CONSTRAINT DF_doctors_updated DEFAULT SYSUTCDATETIME(),
        row_ver                 rowversion NOT NULL,
        CONSTRAINT PK_doctors PRIMARY KEY CLUSTERED (doctor_id),
        CONSTRAINT UQ_doctors_public_id UNIQUE (public_id),
        CONSTRAINT FK_doctors_employee FOREIGN KEY (employee_id) REFERENCES dbo.employees(employee_id),
        CONSTRAINT UQ_doctors_employee UNIQUE (employee_id),
        CONSTRAINT UQ_doctors_license UNIQUE (medical_license_no),
        CONSTRAINT CK_doctors_slot CHECK (default_slot_minutes BETWEEN 5 AND 240),
        CONSTRAINT CK_doctors_license_dates CHECK
            (license_expiry_date IS NULL OR license_issued_date IS NULL OR license_expiry_date >= license_issued_date)
    );
END;
GO

IF COL_LENGTH(N'dbo.doctors', N'public_id') IS NULL
    ALTER TABLE dbo.doctors ADD public_id uniqueidentifier NULL;
IF EXISTS (SELECT 1 FROM sys.columns WHERE object_id=OBJECT_ID(N'dbo.doctors') AND name=N'public_id' AND is_nullable=1)
BEGIN
    EXEC sys.sp_executesql N'UPDATE dbo.doctors SET public_id=NEWID() WHERE public_id IS NULL;';
    EXEC sys.sp_executesql N'ALTER TABLE dbo.doctors ALTER COLUMN public_id uniqueidentifier NOT NULL;';
END;
IF NOT EXISTS (SELECT 1 FROM sys.default_constraints WHERE parent_object_id=OBJECT_ID(N'dbo.doctors') AND name=N'DF_doctors_public_id')
    EXEC sys.sp_executesql N'ALTER TABLE dbo.doctors ADD CONSTRAINT DF_doctors_public_id DEFAULT NEWSEQUENTIALID() FOR public_id;';
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id=OBJECT_ID(N'dbo.doctors') AND name=N'UX_doctors_public_id')
    EXEC sys.sp_executesql N'CREATE UNIQUE INDEX UX_doctors_public_id ON dbo.doctors(public_id);';
GO

IF OBJECT_ID(N'dbo.doctor_branch_assignments', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.doctor_branch_assignments
    (
        doctor_branch_assignment_id bigint IDENTITY(1,1) NOT NULL,
        doctor_id                    bigint NOT NULL,
        branch_id                    bigint NOT NULL,
        effective_from               date NOT NULL,
        effective_to                 date NULL,
        is_primary                   bit NOT NULL CONSTRAINT DF_doctor_branch_primary DEFAULT (0),
        is_active                    bit NOT NULL CONSTRAINT DF_doctor_branch_active DEFAULT (1),
        created_at_utc               datetime2(3) NOT NULL CONSTRAINT DF_doctor_branch_created DEFAULT SYSUTCDATETIME(),
        CONSTRAINT PK_doctor_branch_assignments PRIMARY KEY CLUSTERED (doctor_branch_assignment_id),
        CONSTRAINT FK_doctor_branch_doctor FOREIGN KEY (doctor_id) REFERENCES dbo.doctors(doctor_id),
        CONSTRAINT FK_doctor_branch_branch FOREIGN KEY (branch_id) REFERENCES dbo.branches(branch_id),
        CONSTRAINT UQ_doctor_branch_period UNIQUE (doctor_id, branch_id, effective_from),
        CONSTRAINT CK_doctor_branch_period CHECK (effective_to IS NULL OR effective_to >= effective_from)
    );
END;
GO

IF OBJECT_ID(N'dbo.doctor_specialties', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.doctor_specialties
    (
        doctor_id       bigint NOT NULL,
        specialty_id    bigint NOT NULL,
        is_primary      bit NOT NULL CONSTRAINT DF_doctor_specialties_primary DEFAULT (0),
        certified_at    date NULL,
        CONSTRAINT PK_doctor_specialties PRIMARY KEY CLUSTERED (doctor_id, specialty_id),
        CONSTRAINT FK_doctor_specialties_doctor FOREIGN KEY (doctor_id) REFERENCES dbo.doctors(doctor_id),
        CONSTRAINT FK_doctor_specialties_specialty FOREIGN KEY (specialty_id) REFERENCES dbo.specialties(specialty_id)
    );
END;
GO

IF OBJECT_ID(N'dbo.doctor_services', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.doctor_services
    (
        doctor_id       bigint NOT NULL,
        service_id      bigint NOT NULL,
        custom_duration_min smallint NULL,
        is_active       bit NOT NULL CONSTRAINT DF_doctor_services_active DEFAULT (1),
        CONSTRAINT PK_doctor_services PRIMARY KEY CLUSTERED (doctor_id, service_id),
        CONSTRAINT FK_doctor_services_doctor FOREIGN KEY (doctor_id) REFERENCES dbo.doctors(doctor_id),
        CONSTRAINT FK_doctor_services_service FOREIGN KEY (service_id) REFERENCES dbo.services(service_id),
        CONSTRAINT CK_doctor_services_duration CHECK
            (custom_duration_min IS NULL OR custom_duration_min BETWEEN 5 AND 480)
    );
END;
GO

/*=============================================================================
  3. BỆNH NHÂN, NGƯỜI THÂN, DỊ ỨNG, BỆNH NỀN VÀ BẢO HIỂM
=============================================================================*/

IF OBJECT_ID(N'dbo.patients', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.patients
    (
        patient_id             bigint IDENTITY(1,1) NOT NULL,
        public_id              uniqueidentifier NOT NULL CONSTRAINT DF_patients_public_id DEFAULT NEWSEQUENTIALID(),
        patient_code           varchar(30) NOT NULL,
        registration_branch_id bigint NULL,
        full_name              nvarchar(200) NOT NULL,
        date_of_birth          date NOT NULL,
        gender                 varchar(10) NOT NULL,
        national_id            varchar(30) NULL,
        health_insurance_no    varchar(30) NULL,
        phone                  varchar(20) NULL,
        email                  varchar(254) NULL,
        address_line           nvarchar(300) NULL,
        ward                   nvarchar(100) NULL,
        district               nvarchar(100) NULL,
        province               nvarchar(100) NULL,
        blood_type             varchar(3) NULL,
        occupation             nvarchar(150) NULL,
        status                 varchar(20) NOT NULL CONSTRAINT DF_patients_status DEFAULT ('ACTIVE'),
        merged_into_patient_id bigint NULL,
        created_by_user_id     bigint NULL,
        created_at_utc         datetime2(3) NOT NULL CONSTRAINT DF_patients_created DEFAULT SYSUTCDATETIME(),
        updated_at_utc         datetime2(3) NOT NULL CONSTRAINT DF_patients_updated DEFAULT SYSUTCDATETIME(),
        national_id_normalized AS CONVERT(varchar(30), NULLIF(REPLACE(REPLACE(LTRIM(RTRIM(national_id)), ' ', ''), '-', ''), '')) PERSISTED,
        phone_normalized       AS CONVERT(varchar(20), NULLIF(REPLACE(REPLACE(REPLACE(LTRIM(RTRIM(phone)), ' ', ''), '-', ''), '.', ''), '')) PERSISTED,
        row_ver                rowversion NOT NULL,
        CONSTRAINT PK_patients PRIMARY KEY CLUSTERED (patient_id),
        CONSTRAINT UQ_patients_code UNIQUE (patient_code),
        CONSTRAINT FK_patients_merged FOREIGN KEY (merged_into_patient_id) REFERENCES dbo.patients(patient_id),
        CONSTRAINT FK_patients_creator FOREIGN KEY (created_by_user_id) REFERENCES dbo.users(user_id),
        CONSTRAINT FK_patients_registration_branch FOREIGN KEY (registration_branch_id) REFERENCES dbo.branches(branch_id),
        CONSTRAINT CK_patients_gender CHECK (gender IN ('MALE','FEMALE','OTHER')),
        CONSTRAINT CK_patients_blood CHECK (blood_type IS NULL OR blood_type IN ('A+','A-','B+','B-','AB+','AB-','O+','O-')),
        CONSTRAINT CK_patients_status CHECK (status IN ('ACTIVE','INACTIVE','DECEASED','MERGED')),
        CONSTRAINT CK_patients_merge CHECK
            ((status = 'MERGED' AND merged_into_patient_id IS NOT NULL AND merged_into_patient_id <> patient_id)
             OR (status <> 'MERGED' AND merged_into_patient_id IS NULL)),
        CONSTRAINT CK_patients_national_id_not_blank CHECK
            (national_id IS NULL OR LEN(LTRIM(RTRIM(national_id))) > 0)
    );
END;
GO

IF COL_LENGTH(N'dbo.patients', N'public_id') IS NULL
    ALTER TABLE dbo.patients ADD public_id uniqueidentifier NULL;
IF EXISTS (SELECT 1 FROM sys.columns WHERE object_id=OBJECT_ID(N'dbo.patients') AND name=N'public_id' AND is_nullable=1)
BEGIN
    EXEC sys.sp_executesql N'UPDATE dbo.patients SET public_id=NEWID() WHERE public_id IS NULL;';
    EXEC sys.sp_executesql N'ALTER TABLE dbo.patients ALTER COLUMN public_id uniqueidentifier NOT NULL;';
END;
IF NOT EXISTS (SELECT 1 FROM sys.default_constraints WHERE parent_object_id=OBJECT_ID(N'dbo.patients') AND name=N'DF_patients_public_id')
    EXEC sys.sp_executesql N'ALTER TABLE dbo.patients ADD CONSTRAINT DF_patients_public_id DEFAULT NEWSEQUENTIALID() FOR public_id;';
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id=OBJECT_ID(N'dbo.patients') AND name=N'UX_patients_public_id')
    EXEC sys.sp_executesql N'CREATE UNIQUE INDEX UX_patients_public_id ON dbo.patients(public_id);';
IF COL_LENGTH(N'dbo.patients', N'registration_branch_id') IS NULL
    ALTER TABLE dbo.patients ADD registration_branch_id bigint NULL;
IF NOT EXISTS (SELECT 1 FROM sys.foreign_keys WHERE parent_object_id=OBJECT_ID(N'dbo.patients') AND name=N'FK_patients_registration_branch')
    ALTER TABLE dbo.patients ADD CONSTRAINT FK_patients_registration_branch FOREIGN KEY (registration_branch_id) REFERENCES dbo.branches(branch_id);
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id=OBJECT_ID(N'dbo.patients') AND name=N'IX_patients_registration_branch')
    CREATE INDEX IX_patients_registration_branch ON dbo.patients(registration_branch_id,patient_id) INCLUDE(patient_code,full_name,date_of_birth,phone,status);
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'dbo.patients') AND name = N'UX_patients_national_id')
    CREATE UNIQUE INDEX UX_patients_national_id ON dbo.patients(national_id_normalized)
    WHERE national_id IS NOT NULL;
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'dbo.patients') AND name = N'IX_patients_search')
    CREATE INDEX IX_patients_search ON dbo.patients(phone_normalized, full_name, date_of_birth)
    INCLUDE (patient_code, status);
GO

IF OBJECT_ID(N'dbo.patient_merge_history', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.patient_merge_history
    (
        patient_merge_id bigint IDENTITY(1,1) NOT NULL CONSTRAINT PK_patient_merge_history PRIMARY KEY,
        source_patient_id bigint NOT NULL CONSTRAINT UQ_patient_merge_source UNIQUE,
        target_patient_id bigint NOT NULL,
        performed_by_user_id bigint NOT NULL,
        reason nvarchar(500) NOT NULL,
        merged_at_utc datetime2(3) NOT NULL CONSTRAINT DF_patient_merge_time DEFAULT SYSUTCDATETIME(),
        source_snapshot_json nvarchar(max) NOT NULL,
        CONSTRAINT FK_patient_merge_source FOREIGN KEY(source_patient_id) REFERENCES dbo.patients(patient_id),
        CONSTRAINT FK_patient_merge_target FOREIGN KEY(target_patient_id) REFERENCES dbo.patients(patient_id),
        CONSTRAINT FK_patient_merge_actor FOREIGN KEY(performed_by_user_id) REFERENCES dbo.users(user_id),
        CONSTRAINT CK_patient_merge_distinct CHECK(source_patient_id<>target_patient_id),
        CONSTRAINT CK_patient_merge_reason CHECK(LEN(TRIM(reason))>=20),
        CONSTRAINT CK_patient_merge_snapshot CHECK(ISJSON(source_snapshot_json)=1)
    );
END;
GO

IF OBJECT_ID(N'dbo.user_patient_access', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.user_patient_access
    (
        user_patient_access_id bigint IDENTITY(1,1) NOT NULL,
        public_id               uniqueidentifier NOT NULL CONSTRAINT DF_user_patient_access_public_id DEFAULT NEWSEQUENTIALID(),
        user_id                 bigint NOT NULL,
        patient_id              bigint NOT NULL,
        relationship_type       varchar(20) NOT NULL,
        status                  varchar(20) NOT NULL CONSTRAINT DF_user_patient_status DEFAULT ('PENDING'),
        is_booking_allowed      bit NOT NULL CONSTRAINT DF_user_patient_booking DEFAULT (1),
        verified_by_user_id     bigint NULL,
        verified_branch_id      bigint NULL,
        verified_at_utc         datetime2(3) NULL,
        revoked_by_user_id      bigint NULL,
        revoked_at_utc          datetime2(3) NULL,
        revocation_reason       nvarchar(500) NULL,
        created_at_utc          datetime2(3) NOT NULL CONSTRAINT DF_user_patient_created DEFAULT SYSUTCDATETIME(),
        row_ver                 rowversion NOT NULL,
        CONSTRAINT PK_user_patient_access PRIMARY KEY CLUSTERED (user_patient_access_id),
        CONSTRAINT UQ_user_patient_access_public_id UNIQUE (public_id),
        CONSTRAINT FK_user_patient_user FOREIGN KEY (user_id) REFERENCES dbo.users(user_id),
        CONSTRAINT FK_user_patient_patient FOREIGN KEY (patient_id) REFERENCES dbo.patients(patient_id),
        CONSTRAINT FK_user_patient_verifier FOREIGN KEY (verified_by_user_id) REFERENCES dbo.users(user_id),
        CONSTRAINT FK_user_patient_verified_branch FOREIGN KEY (verified_branch_id) REFERENCES dbo.branches(branch_id),
        CONSTRAINT FK_user_patient_revoker FOREIGN KEY (revoked_by_user_id) REFERENCES dbo.users(user_id),
        CONSTRAINT UQ_user_patient UNIQUE (user_id, patient_id),
        CONSTRAINT CK_user_patient_relationship CHECK (relationship_type IN
            ('SELF','CHILD','SPOUSE','PARENT','GUARDIAN','OTHER')),
        CONSTRAINT CK_user_patient_status CHECK (status IN ('PENDING','ACTIVE','REVOKED')),
        CONSTRAINT CK_user_patient_verified CHECK
            ((status = 'ACTIVE' AND verified_at_utc IS NOT NULL) OR status <> 'ACTIVE')
    );
END;
GO

IF COL_LENGTH(N'dbo.user_patient_access', N'public_id') IS NULL
    ALTER TABLE dbo.user_patient_access ADD public_id uniqueidentifier NULL;
IF EXISTS (SELECT 1 FROM sys.columns WHERE object_id=OBJECT_ID(N'dbo.user_patient_access') AND name=N'public_id' AND is_nullable=1)
BEGIN
    EXEC sys.sp_executesql N'UPDATE dbo.user_patient_access SET public_id=NEWID() WHERE public_id IS NULL;';
    EXEC sys.sp_executesql N'ALTER TABLE dbo.user_patient_access ALTER COLUMN public_id uniqueidentifier NOT NULL;';
END;
IF NOT EXISTS (SELECT 1 FROM sys.default_constraints WHERE parent_object_id=OBJECT_ID(N'dbo.user_patient_access') AND name=N'DF_user_patient_access_public_id')
    EXEC sys.sp_executesql N'ALTER TABLE dbo.user_patient_access ADD CONSTRAINT DF_user_patient_access_public_id DEFAULT NEWSEQUENTIALID() FOR public_id;';
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id=OBJECT_ID(N'dbo.user_patient_access') AND name=N'UQ_user_patient_access_public_id')
    EXEC sys.sp_executesql N'CREATE UNIQUE INDEX UQ_user_patient_access_public_id ON dbo.user_patient_access(public_id);';
IF COL_LENGTH(N'dbo.user_patient_access', N'verified_branch_id') IS NULL
    ALTER TABLE dbo.user_patient_access ADD verified_branch_id bigint NULL;
IF COL_LENGTH(N'dbo.user_patient_access', N'revoked_by_user_id') IS NULL
    ALTER TABLE dbo.user_patient_access ADD revoked_by_user_id bigint NULL;
IF COL_LENGTH(N'dbo.user_patient_access', N'revocation_reason') IS NULL
    ALTER TABLE dbo.user_patient_access ADD revocation_reason nvarchar(500) NULL;
IF COL_LENGTH(N'dbo.user_patient_access', N'row_ver') IS NULL
    ALTER TABLE dbo.user_patient_access ADD row_ver rowversion NOT NULL;
IF NOT EXISTS (SELECT 1 FROM sys.foreign_keys WHERE parent_object_id=OBJECT_ID(N'dbo.user_patient_access') AND name=N'FK_user_patient_verified_branch')
    ALTER TABLE dbo.user_patient_access ADD CONSTRAINT FK_user_patient_verified_branch FOREIGN KEY (verified_branch_id) REFERENCES dbo.branches(branch_id);
IF NOT EXISTS (SELECT 1 FROM sys.foreign_keys WHERE parent_object_id=OBJECT_ID(N'dbo.user_patient_access') AND name=N'FK_user_patient_revoker')
    ALTER TABLE dbo.user_patient_access ADD CONSTRAINT FK_user_patient_revoker FOREIGN KEY (revoked_by_user_id) REFERENCES dbo.users(user_id);
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id=OBJECT_ID(N'dbo.user_patient_access') AND name=N'IX_user_patient_access_patient')
    CREATE INDEX IX_user_patient_access_patient ON dbo.user_patient_access(patient_id,user_id)
    INCLUDE (status,relationship_type);
GO

IF OBJECT_ID(N'dbo.patient_access_requests', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.patient_access_requests
    (
        patient_access_request_id bigint IDENTITY(1,1) NOT NULL,
        public_id                  uniqueidentifier NOT NULL CONSTRAINT DF_patient_access_requests_public_id DEFAULT NEWSEQUENTIALID(),
        requester_user_id          bigint NOT NULL,
        branch_id                  bigint NOT NULL,
        patient_id                 bigint NULL,
        patient_reference_mask     varchar(30) NOT NULL,
        relationship_type          varchar(20) NOT NULL,
        request_note               nvarchar(500) NULL,
        status                     varchar(20) NOT NULL CONSTRAINT DF_patient_access_requests_status DEFAULT ('PENDING'),
        decision_reason            nvarchar(500) NULL,
        decided_by_user_id         bigint NULL,
        decided_at_utc             datetime2(3) NULL,
        cancelled_at_utc           datetime2(3) NULL,
        expires_at_utc             datetime2(3) NOT NULL,
        idempotency_key            uniqueidentifier NOT NULL,
        request_hash               binary(32) NOT NULL,
        created_at_utc             datetime2(3) NOT NULL CONSTRAINT DF_patient_access_requests_created DEFAULT SYSUTCDATETIME(),
        row_ver                    rowversion NOT NULL,
        CONSTRAINT PK_patient_access_requests PRIMARY KEY CLUSTERED (patient_access_request_id),
        CONSTRAINT UQ_patient_access_requests_public_id UNIQUE (public_id),
        CONSTRAINT UQ_patient_access_requests_idempotency UNIQUE (requester_user_id,idempotency_key),
        CONSTRAINT FK_patient_access_requests_requester FOREIGN KEY (requester_user_id) REFERENCES dbo.users(user_id),
        CONSTRAINT FK_patient_access_requests_branch FOREIGN KEY (branch_id) REFERENCES dbo.branches(branch_id),
        CONSTRAINT FK_patient_access_requests_patient FOREIGN KEY (patient_id) REFERENCES dbo.patients(patient_id),
        CONSTRAINT FK_patient_access_requests_decider FOREIGN KEY (decided_by_user_id) REFERENCES dbo.users(user_id),
        CONSTRAINT CK_patient_access_requests_relationship CHECK
            (relationship_type IN ('SELF','CHILD','SPOUSE','PARENT','GUARDIAN','OTHER')),
        CONSTRAINT CK_patient_access_requests_status CHECK
            (status IN ('PENDING','APPROVED','REJECTED','CANCELLED')),
        CONSTRAINT CK_patient_access_requests_state CHECK
        (
            (status='PENDING' AND decided_by_user_id IS NULL AND decided_at_utc IS NULL AND cancelled_at_utc IS NULL)
            OR (status IN ('APPROVED','REJECTED') AND decided_by_user_id IS NOT NULL AND decided_at_utc IS NOT NULL AND cancelled_at_utc IS NULL)
            OR (status='CANCELLED' AND decided_by_user_id IS NULL AND decided_at_utc IS NULL AND cancelled_at_utc IS NOT NULL)
        ),
        CONSTRAINT CK_patient_access_requests_approved_patient CHECK
            (status<>'APPROVED' OR patient_id IS NOT NULL),
        CONSTRAINT CK_patient_access_requests_expiry CHECK (expires_at_utc>created_at_utc)
    );
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id=OBJECT_ID(N'dbo.patient_access_requests') AND name=N'IX_patient_access_requests_staff_queue')
    CREATE INDEX IX_patient_access_requests_staff_queue
    ON dbo.patient_access_requests(branch_id,status,created_at_utc)
    INCLUDE (public_id,requester_user_id,patient_id,relationship_type,expires_at_utc);
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id=OBJECT_ID(N'dbo.patient_access_requests') AND name=N'IX_patient_access_requests_requester')
    CREATE INDEX IX_patient_access_requests_requester
    ON dbo.patient_access_requests(requester_user_id,created_at_utc DESC)
    INCLUDE (public_id,status,relationship_type,expires_at_utc);
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id=OBJECT_ID(N'dbo.patient_access_requests') AND name=N'IX_patient_access_requests_patient_status')
    CREATE INDEX IX_patient_access_requests_patient_status
    ON dbo.patient_access_requests(patient_id,status);
GO

IF OBJECT_ID(N'dbo.patient_emergency_contacts', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.patient_emergency_contacts
    (
        emergency_contact_id bigint IDENTITY(1,1) NOT NULL,
        patient_id            bigint NOT NULL,
        full_name             nvarchar(200) NOT NULL,
        relationship_name     nvarchar(80) NULL,
        phone                 varchar(20) NOT NULL,
        is_primary            bit NOT NULL CONSTRAINT DF_emergency_primary DEFAULT (0),
        CONSTRAINT PK_patient_emergency_contacts PRIMARY KEY CLUSTERED (emergency_contact_id),
        CONSTRAINT FK_emergency_patient FOREIGN KEY (patient_id) REFERENCES dbo.patients(patient_id)
    );
END;
GO

IF OBJECT_ID(N'dbo.allergens', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.allergens
    (
        allergen_id       bigint IDENTITY(1,1) NOT NULL,
        public_id         uniqueidentifier NOT NULL CONSTRAINT DF_allergens_public_id DEFAULT NEWID(),
        canonical_name    nvarchar(200) NOT NULL,
        allergen_type     varchar(20) NOT NULL CONSTRAINT DF_allergens_type DEFAULT ('DRUG'),
        is_active         bit NOT NULL CONSTRAINT DF_allergens_active DEFAULT (1),
        created_at_utc    datetime2(3) NOT NULL CONSTRAINT DF_allergens_created DEFAULT SYSUTCDATETIME(),
        CONSTRAINT PK_allergens PRIMARY KEY CLUSTERED (allergen_id),
        CONSTRAINT UQ_allergens_public_id UNIQUE (public_id),
        CONSTRAINT UQ_allergens_name_type UNIQUE (canonical_name,allergen_type),
        CONSTRAINT CK_allergens_name CHECK (LEN(TRIM(canonical_name)) BETWEEN 2 AND 200),
        CONSTRAINT CK_allergens_type CHECK (allergen_type IN ('DRUG','FOOD','ENVIRONMENT','OTHER'))
    );
END;
GO

IF OBJECT_ID(N'dbo.patient_allergies', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.patient_allergies
    (
        patient_allergy_id bigint IDENTITY(1,1) NOT NULL,
        patient_id         bigint NOT NULL,
        allergen_name      nvarchar(200) NOT NULL,
        allergy_type       varchar(20) NOT NULL,
        severity           varchar(20) NOT NULL,
        reaction           nvarchar(500) NULL,
        noted_at           date NULL,
        is_active          bit NOT NULL CONSTRAINT DF_allergies_active DEFAULT (1),
        recorded_by_user_id bigint NULL,
        created_at_utc     datetime2(3) NOT NULL CONSTRAINT DF_allergies_created DEFAULT SYSUTCDATETIME(),
        CONSTRAINT PK_patient_allergies PRIMARY KEY CLUSTERED (patient_allergy_id),
        CONSTRAINT FK_allergies_patient FOREIGN KEY (patient_id) REFERENCES dbo.patients(patient_id),
        CONSTRAINT FK_allergies_recorder FOREIGN KEY (recorded_by_user_id) REFERENCES dbo.users(user_id),
        CONSTRAINT CK_allergies_type CHECK (allergy_type IN ('DRUG','FOOD','ENVIRONMENT','OTHER')),
        CONSTRAINT CK_allergies_severity CHECK (severity IN ('MILD','MODERATE','SEVERE','UNKNOWN'))
    );
END;
GO

IF COL_LENGTH(N'dbo.patient_allergies',N'allergen_id') IS NULL
    ALTER TABLE dbo.patient_allergies ADD allergen_id bigint NULL;
IF NOT EXISTS (SELECT 1 FROM sys.foreign_keys WHERE parent_object_id=OBJECT_ID(N'dbo.patient_allergies')
    AND name=N'FK_patient_allergies_allergen')
    ALTER TABLE dbo.patient_allergies ADD CONSTRAINT FK_patient_allergies_allergen
    FOREIGN KEY(allergen_id) REFERENCES dbo.allergens(allergen_id);
GO

-- Chuẩn hóa các dị ứng thuốc cũ mà không xóa tên hiển thị gốc trong hồ sơ bệnh nhân.
INSERT dbo.allergens(canonical_name,allergen_type)
SELECT source.canonical_name,'DRUG'
FROM
(
    SELECT TRIM(allergen_name) AS canonical_name,
           ROW_NUMBER() OVER (PARTITION BY TRIM(allergen_name) ORDER BY patient_allergy_id) AS rn
    FROM dbo.patient_allergies
    WHERE allergy_type='DRUG' AND LEN(TRIM(allergen_name)) BETWEEN 2 AND 200
) source
WHERE source.rn=1
  AND NOT EXISTS (SELECT 1 FROM dbo.allergens a
                  WHERE a.allergen_type='DRUG' AND a.canonical_name=source.canonical_name);
UPDATE pa SET allergen_id=a.allergen_id
FROM dbo.patient_allergies pa
JOIN dbo.allergens a ON a.allergen_type='DRUG' AND a.canonical_name=TRIM(pa.allergen_name)
WHERE pa.allergy_type='DRUG' AND pa.allergen_id IS NULL;
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id=OBJECT_ID(N'dbo.patient_allergies')
    AND name=N'IX_patient_allergies_active_drug')
    CREATE INDEX IX_patient_allergies_active_drug
    ON dbo.patient_allergies(patient_id,allergy_type,is_active)
    INCLUDE(allergen_id,allergen_name,severity,reaction);
GO

IF OBJECT_ID(N'dbo.patient_conditions', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.patient_conditions
    (
        patient_condition_id bigint IDENTITY(1,1) NOT NULL,
        patient_id           bigint NOT NULL,
        condition_code       varchar(30) NULL,
        condition_name       nvarchar(200) NOT NULL,
        diagnosed_date       date NULL,
        status               varchar(20) NOT NULL CONSTRAINT DF_conditions_status DEFAULT ('ACTIVE'),
        notes                nvarchar(1000) NULL,
        recorded_by_user_id  bigint NULL,
        created_at_utc       datetime2(3) NOT NULL CONSTRAINT DF_conditions_created DEFAULT SYSUTCDATETIME(),
        CONSTRAINT PK_patient_conditions PRIMARY KEY CLUSTERED (patient_condition_id),
        CONSTRAINT FK_conditions_patient FOREIGN KEY (patient_id) REFERENCES dbo.patients(patient_id),
        CONSTRAINT FK_conditions_recorder FOREIGN KEY (recorded_by_user_id) REFERENCES dbo.users(user_id),
        CONSTRAINT CK_conditions_status CHECK (status IN ('ACTIVE','CONTROLLED','RESOLVED'))
    );
END;
GO

IF OBJECT_ID(N'dbo.insurance_providers', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.insurance_providers
    (
        insurance_provider_id bigint IDENTITY(1,1) NOT NULL,
        provider_code         varchar(30) NOT NULL,
        provider_name         nvarchar(200) NOT NULL,
        phone                 varchar(20) NULL,
        is_active             bit NOT NULL CONSTRAINT DF_insurance_providers_active DEFAULT (1),
        CONSTRAINT PK_insurance_providers PRIMARY KEY CLUSTERED (insurance_provider_id),
        CONSTRAINT UQ_insurance_providers_code UNIQUE (provider_code)
    );
END;
GO

IF OBJECT_ID(N'dbo.patient_insurances', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.patient_insurances
    (
        patient_insurance_id bigint IDENTITY(1,1) NOT NULL,
        patient_id           bigint NOT NULL,
        insurance_provider_id bigint NOT NULL,
        policy_number        varchar(50) NOT NULL,
        valid_from           date NOT NULL,
        valid_to             date NOT NULL,
        coverage_percent     decimal(5,2) NOT NULL CONSTRAINT DF_patient_insurance_coverage DEFAULT (0),
        is_primary           bit NOT NULL CONSTRAINT DF_patient_insurance_primary DEFAULT (0),
        is_active            bit NOT NULL CONSTRAINT DF_patient_insurance_active DEFAULT (1),
        CONSTRAINT PK_patient_insurances PRIMARY KEY CLUSTERED (patient_insurance_id),
        CONSTRAINT FK_patient_insurance_patient FOREIGN KEY (patient_id) REFERENCES dbo.patients(patient_id),
        CONSTRAINT FK_patient_insurance_provider FOREIGN KEY (insurance_provider_id)
            REFERENCES dbo.insurance_providers(insurance_provider_id),
        CONSTRAINT UQ_patient_insurance_policy UNIQUE (insurance_provider_id, policy_number),
        CONSTRAINT CK_patient_insurance_dates CHECK (valid_to >= valid_from),
        CONSTRAINT CK_patient_insurance_coverage CHECK (coverage_percent BETWEEN 0 AND 100)
    );
END;
GO

/*=============================================================================
  4. LỊCH LÀM VIỆC, NGHỈ PHÉP VÀ SLOT KHÁM
=============================================================================*/

IF OBJECT_ID(N'dbo.doctor_working_schedules', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.doctor_working_schedules
    (
        working_schedule_id bigint IDENTITY(1,1) NOT NULL,
        public_id            uniqueidentifier NOT NULL CONSTRAINT DF_working_schedules_public_id DEFAULT NEWSEQUENTIALID(),
        doctor_id           bigint NOT NULL,
        branch_id           bigint NOT NULL,
        room_id             bigint NOT NULL,
        weekday_iso         tinyint NOT NULL,
        local_start_time    time(0) NOT NULL,
        local_end_time      time(0) NOT NULL,
        slot_duration_min   smallint NOT NULL,
        booking_horizon_days smallint NULL,
        effective_from      date NOT NULL,
        effective_to        date NULL,
        is_active           bit NOT NULL CONSTRAINT DF_working_schedules_active DEFAULT (1),
        workflow_status     varchar(20) NOT NULL CONSTRAINT DF_working_schedules_workflow DEFAULT ('PUBLISHED'),
        decision_note       nvarchar(500) NULL,
        doctor_confirmed_at_utc datetime2(3) NULL,
        published_at_utc    datetime2(3) NULL,
        created_by_user_id  bigint NOT NULL,
        created_at_utc      datetime2(3) NOT NULL CONSTRAINT DF_working_schedules_created DEFAULT SYSUTCDATETIME(),
        updated_at_utc      datetime2(3) NOT NULL CONSTRAINT DF_working_schedules_updated DEFAULT SYSUTCDATETIME(),
        row_ver             rowversion NOT NULL,
        CONSTRAINT PK_doctor_working_schedules PRIMARY KEY CLUSTERED (working_schedule_id),
        CONSTRAINT FK_working_schedules_doctor FOREIGN KEY (doctor_id) REFERENCES dbo.doctors(doctor_id),
        CONSTRAINT FK_working_schedules_branch FOREIGN KEY (branch_id) REFERENCES dbo.branches(branch_id),
        CONSTRAINT FK_working_schedules_room FOREIGN KEY (room_id) REFERENCES dbo.rooms(room_id),
        CONSTRAINT FK_working_schedules_creator FOREIGN KEY (created_by_user_id) REFERENCES dbo.users(user_id),
        CONSTRAINT CK_working_schedules_weekday CHECK (weekday_iso BETWEEN 1 AND 7),
        CONSTRAINT CK_working_schedules_time CHECK (local_start_time < local_end_time),
        CONSTRAINT CK_working_schedules_slot CHECK (slot_duration_min BETWEEN 5 AND 480),
        CONSTRAINT CK_working_schedules_horizon CHECK
            (booking_horizon_days IS NULL OR booking_horizon_days BETWEEN 1 AND 365),
        CONSTRAINT CK_working_schedules_dates CHECK (effective_to IS NULL OR effective_to >= effective_from)
    );
END;
GO

IF EXISTS (SELECT 1 FROM sys.check_constraints
           WHERE parent_object_id=OBJECT_ID(N'dbo.doctor_working_schedules')
             AND name=N'CK_working_schedules_slot' AND definition LIKE N'%240%')
    ALTER TABLE dbo.doctor_working_schedules DROP CONSTRAINT CK_working_schedules_slot;
IF NOT EXISTS (SELECT 1 FROM sys.check_constraints
               WHERE parent_object_id=OBJECT_ID(N'dbo.doctor_working_schedules')
                 AND name=N'CK_working_schedules_slot')
    ALTER TABLE dbo.doctor_working_schedules ADD CONSTRAINT CK_working_schedules_slot
        CHECK (slot_duration_min BETWEEN 5 AND 480);
GO

IF COL_LENGTH(N'dbo.patient_allergies',N'public_id') IS NULL
    ALTER TABLE dbo.patient_allergies ADD public_id uniqueidentifier NULL;
IF COL_LENGTH(N'dbo.patient_conditions',N'public_id') IS NULL
    ALTER TABLE dbo.patient_conditions ADD public_id uniqueidentifier NULL;
GO
UPDATE dbo.patient_allergies SET public_id=NEWID() WHERE public_id IS NULL;
UPDATE dbo.patient_conditions SET public_id=NEWID() WHERE public_id IS NULL;
GO
IF EXISTS(SELECT 1 FROM sys.columns WHERE object_id=OBJECT_ID(N'dbo.patient_allergies') AND name=N'public_id' AND is_nullable=1)
    ALTER TABLE dbo.patient_allergies ALTER COLUMN public_id uniqueidentifier NOT NULL;
IF EXISTS(SELECT 1 FROM sys.columns WHERE object_id=OBJECT_ID(N'dbo.patient_conditions') AND name=N'public_id' AND is_nullable=1)
    ALTER TABLE dbo.patient_conditions ALTER COLUMN public_id uniqueidentifier NOT NULL;
IF NOT EXISTS(SELECT 1 FROM sys.default_constraints WHERE parent_object_id=OBJECT_ID(N'dbo.patient_allergies') AND name=N'DF_patient_allergies_public_id')
    ALTER TABLE dbo.patient_allergies ADD CONSTRAINT DF_patient_allergies_public_id DEFAULT NEWSEQUENTIALID() FOR public_id;
IF NOT EXISTS(SELECT 1 FROM sys.default_constraints WHERE parent_object_id=OBJECT_ID(N'dbo.patient_conditions') AND name=N'DF_patient_conditions_public_id')
    ALTER TABLE dbo.patient_conditions ADD CONSTRAINT DF_patient_conditions_public_id DEFAULT NEWSEQUENTIALID() FOR public_id;
IF NOT EXISTS(SELECT 1 FROM sys.indexes WHERE object_id=OBJECT_ID(N'dbo.patient_allergies') AND name=N'UX_patient_allergies_public_id')
    CREATE UNIQUE INDEX UX_patient_allergies_public_id ON dbo.patient_allergies(public_id);
IF NOT EXISTS(SELECT 1 FROM sys.indexes WHERE object_id=OBJECT_ID(N'dbo.patient_conditions') AND name=N'UX_patient_conditions_public_id')
    CREATE UNIQUE INDEX UX_patient_conditions_public_id ON dbo.patient_conditions(public_id);
GO

IF COL_LENGTH(N'dbo.patient_emergency_contacts',N'is_active') IS NULL
    ALTER TABLE dbo.patient_emergency_contacts ADD is_active bit NOT NULL
        CONSTRAINT DF_patient_emergency_contacts_active DEFAULT (1);
IF COL_LENGTH(N'dbo.patient_emergency_contacts',N'created_at_utc') IS NULL
    ALTER TABLE dbo.patient_emergency_contacts ADD created_at_utc datetime2(3) NOT NULL
        CONSTRAINT DF_patient_emergency_contacts_created DEFAULT SYSUTCDATETIME();
IF NOT EXISTS(SELECT 1 FROM sys.indexes WHERE object_id=OBJECT_ID(N'dbo.patient_emergency_contacts')
    AND name=N'IX_patient_emergency_contacts_patient_active')
    CREATE INDEX IX_patient_emergency_contacts_patient_active
    ON dbo.patient_emergency_contacts(patient_id,is_active);
GO

IF COL_LENGTH(N'dbo.doctor_working_schedules', N'workflow_status') IS NULL
    ALTER TABLE dbo.doctor_working_schedules ADD workflow_status varchar(20) NOT NULL
        CONSTRAINT DF_working_schedules_workflow DEFAULT ('PUBLISHED');
IF COL_LENGTH(N'dbo.doctor_working_schedules', N'decision_note') IS NULL
    ALTER TABLE dbo.doctor_working_schedules ADD decision_note nvarchar(500) NULL;
IF COL_LENGTH(N'dbo.doctor_working_schedules', N'doctor_confirmed_at_utc') IS NULL
    ALTER TABLE dbo.doctor_working_schedules ADD doctor_confirmed_at_utc datetime2(3) NULL;
IF COL_LENGTH(N'dbo.doctor_working_schedules', N'published_at_utc') IS NULL
    ALTER TABLE dbo.doctor_working_schedules ADD published_at_utc datetime2(3) NULL;
GO

IF NOT EXISTS (SELECT 1 FROM sys.check_constraints WHERE parent_object_id=OBJECT_ID(N'dbo.doctor_working_schedules')
               AND name=N'CK_working_schedules_workflow')
    ALTER TABLE dbo.doctor_working_schedules ADD CONSTRAINT CK_working_schedules_workflow
        CHECK (workflow_status IN ('PROPOSED','DOCTOR_CONFIRMED','REJECTED','PUBLISHED')
               AND (workflow_status = 'PUBLISHED' OR is_active=0));
GO

IF COL_LENGTH(N'dbo.doctor_working_schedules', N'public_id') IS NULL
BEGIN
    ALTER TABLE dbo.doctor_working_schedules ADD public_id uniqueidentifier NULL;
    EXEC sys.sp_executesql N'UPDATE dbo.doctor_working_schedules SET public_id=NEWID() WHERE public_id IS NULL;';
    EXEC sys.sp_executesql N'ALTER TABLE dbo.doctor_working_schedules ALTER COLUMN public_id uniqueidentifier NOT NULL;';
END;
IF NOT EXISTS (SELECT 1 FROM sys.default_constraints WHERE parent_object_id=OBJECT_ID(N'dbo.doctor_working_schedules') AND name=N'DF_working_schedules_public_id')
    EXEC sys.sp_executesql N'ALTER TABLE dbo.doctor_working_schedules ADD CONSTRAINT DF_working_schedules_public_id DEFAULT NEWSEQUENTIALID() FOR public_id;';
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id=OBJECT_ID(N'dbo.doctor_working_schedules') AND name=N'UQ_working_schedules_public_id')
    EXEC sys.sp_executesql N'CREATE UNIQUE INDEX UQ_working_schedules_public_id ON dbo.doctor_working_schedules(public_id);';
GO

IF OBJECT_ID(N'dbo.doctor_schedule_breaks', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.doctor_schedule_breaks
    (
        schedule_break_id    bigint IDENTITY(1,1) NOT NULL,
        working_schedule_id  bigint NOT NULL,
        local_start_time     time(0) NOT NULL,
        local_end_time       time(0) NOT NULL,
        break_name           nvarchar(100) NULL,
        CONSTRAINT PK_doctor_schedule_breaks PRIMARY KEY CLUSTERED (schedule_break_id),
        CONSTRAINT FK_schedule_breaks_schedule FOREIGN KEY (working_schedule_id)
            REFERENCES dbo.doctor_working_schedules(working_schedule_id),
        CONSTRAINT CK_schedule_breaks_time CHECK (local_start_time < local_end_time)
    );
END;
GO

IF OBJECT_ID(N'dbo.doctor_time_off', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.doctor_time_off
    (
        doctor_time_off_id bigint IDENTITY(1,1) NOT NULL,
        public_id          uniqueidentifier NOT NULL CONSTRAINT DF_time_off_public_id DEFAULT NEWSEQUENTIALID(),
        doctor_id          bigint NOT NULL,
        branch_id          bigint NULL,
        starts_at_utc      datetime2(3) NOT NULL,
        ends_at_utc        datetime2(3) NOT NULL,
        reason             nvarchar(500) NULL,
        decision_note      nvarchar(500) NULL,
        status             varchar(20) NOT NULL CONSTRAINT DF_time_off_status DEFAULT ('PENDING'),
        requested_by_user_id bigint NOT NULL,
        approved_by_user_id bigint NULL,
        approved_at_utc    datetime2(3) NULL,
        created_at_utc     datetime2(3) NOT NULL CONSTRAINT DF_time_off_created DEFAULT SYSUTCDATETIME(),
        CONSTRAINT PK_doctor_time_off PRIMARY KEY CLUSTERED (doctor_time_off_id),
        CONSTRAINT UQ_time_off_public_id UNIQUE (public_id),
        CONSTRAINT FK_time_off_doctor FOREIGN KEY (doctor_id) REFERENCES dbo.doctors(doctor_id),
        CONSTRAINT FK_time_off_branch FOREIGN KEY (branch_id) REFERENCES dbo.branches(branch_id),
        CONSTRAINT FK_time_off_requester FOREIGN KEY (requested_by_user_id) REFERENCES dbo.users(user_id),
        CONSTRAINT FK_time_off_approver FOREIGN KEY (approved_by_user_id) REFERENCES dbo.users(user_id),
        CONSTRAINT CK_time_off_range CHECK (ends_at_utc > starts_at_utc),
        CONSTRAINT CK_time_off_status CHECK (status IN ('PENDING','APPROVED','REJECTED','CANCELLED')),
        CONSTRAINT CK_time_off_approved CHECK
            ((status = 'APPROVED' AND approved_by_user_id IS NOT NULL AND approved_at_utc IS NOT NULL)
             OR status <> 'APPROVED')
    );
END;
GO

IF COL_LENGTH(N'dbo.doctor_time_off', N'public_id') IS NULL
BEGIN
    ALTER TABLE dbo.doctor_time_off ADD public_id uniqueidentifier NULL;
    EXEC sys.sp_executesql N'UPDATE dbo.doctor_time_off SET public_id=NEWID() WHERE public_id IS NULL;';
    EXEC sys.sp_executesql N'ALTER TABLE dbo.doctor_time_off ALTER COLUMN public_id uniqueidentifier NOT NULL;';
END;
IF NOT EXISTS (SELECT 1 FROM sys.default_constraints WHERE parent_object_id=OBJECT_ID(N'dbo.doctor_time_off')
               AND name=N'DF_time_off_public_id')
    EXEC sys.sp_executesql N'ALTER TABLE dbo.doctor_time_off ADD CONSTRAINT DF_time_off_public_id DEFAULT NEWSEQUENTIALID() FOR public_id;';
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id=OBJECT_ID(N'dbo.doctor_time_off') AND name=N'UQ_time_off_public_id')
    EXEC sys.sp_executesql N'CREATE UNIQUE INDEX UQ_time_off_public_id ON dbo.doctor_time_off(public_id);';
IF COL_LENGTH(N'dbo.doctor_time_off', N'decision_note') IS NULL
    ALTER TABLE dbo.doctor_time_off ADD decision_note nvarchar(500) NULL;
GO

IF OBJECT_ID(N'dbo.clinic_holidays', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.clinic_holidays
    (
        clinic_holiday_id bigint IDENTITY(1,1) NOT NULL,
        branch_id         bigint NOT NULL,
        holiday_date      date NOT NULL,
        holiday_name      nvarchar(200) NOT NULL,
        is_closed_all_day bit NOT NULL CONSTRAINT DF_holidays_closed DEFAULT (1),
        local_start_time  time(0) NULL,
        local_end_time    time(0) NULL,
        created_by_user_id bigint NOT NULL,
        CONSTRAINT PK_clinic_holidays PRIMARY KEY CLUSTERED (clinic_holiday_id),
        CONSTRAINT FK_holidays_branch FOREIGN KEY (branch_id) REFERENCES dbo.branches(branch_id),
        CONSTRAINT FK_holidays_creator FOREIGN KEY (created_by_user_id) REFERENCES dbo.users(user_id),
        CONSTRAINT UQ_holidays_branch_date_name UNIQUE (branch_id, holiday_date, holiday_name),
        CONSTRAINT CK_holidays_time CHECK
        (
            (is_closed_all_day = 1 AND local_start_time IS NULL AND local_end_time IS NULL)
            OR (is_closed_all_day = 0 AND local_start_time IS NOT NULL
                AND local_end_time IS NOT NULL AND local_start_time < local_end_time)
        )
    );
END;
GO

IF OBJECT_ID(N'dbo.appointment_slots', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.appointment_slots
    (
        slot_id                bigint IDENTITY(1,1) NOT NULL,
        public_id              uniqueidentifier NOT NULL CONSTRAINT DF_slots_public_id DEFAULT NEWSEQUENTIALID(),
        working_schedule_id    bigint NOT NULL,
        doctor_id              bigint NOT NULL,
        branch_id              bigint NOT NULL,
        room_id                bigint NOT NULL,
        service_date_local     date NOT NULL,
        start_time_local       time(0) NOT NULL,
        end_time_local         time(0) NOT NULL,
        starts_at_utc          datetime2(3) NOT NULL,
        ends_at_utc            datetime2(3) NOT NULL,
        booking_opens_at_utc   datetime2(3) NOT NULL,
        booking_closes_at_utc  datetime2(3) NOT NULL,
        status                 varchar(20) NOT NULL CONSTRAINT DF_slots_status DEFAULT ('OPEN'),
        blocked_reason         nvarchar(300) NULL,
        created_at_utc         datetime2(3) NOT NULL CONSTRAINT DF_slots_created DEFAULT SYSUTCDATETIME(),
        updated_at_utc         datetime2(3) NOT NULL CONSTRAINT DF_slots_updated DEFAULT SYSUTCDATETIME(),
        row_ver                rowversion NOT NULL,
        CONSTRAINT PK_appointment_slots PRIMARY KEY CLUSTERED (slot_id),
        CONSTRAINT FK_slots_schedule FOREIGN KEY (working_schedule_id)
            REFERENCES dbo.doctor_working_schedules(working_schedule_id),
        CONSTRAINT FK_slots_doctor FOREIGN KEY (doctor_id) REFERENCES dbo.doctors(doctor_id),
        CONSTRAINT FK_slots_branch FOREIGN KEY (branch_id) REFERENCES dbo.branches(branch_id),
        CONSTRAINT FK_slots_room FOREIGN KEY (room_id) REFERENCES dbo.rooms(room_id),
        CONSTRAINT UQ_slots_doctor_start UNIQUE (doctor_id, starts_at_utc),
        CONSTRAINT CK_slots_local_time CHECK (start_time_local < end_time_local),
        CONSTRAINT CK_slots_utc_time CHECK (starts_at_utc < ends_at_utc),
        CONSTRAINT CK_slots_booking_window CHECK (booking_opens_at_utc < booking_closes_at_utc
                                                   AND booking_closes_at_utc <= starts_at_utc),
        CONSTRAINT CK_slots_status CHECK (status IN ('OPEN','BOOKED','BLOCKED','CANCELLED')),
        CONSTRAINT CK_slots_block_reason CHECK
            ((status = 'BLOCKED' AND blocked_reason IS NOT NULL) OR status <> 'BLOCKED')
    );
END;
GO

IF COL_LENGTH(N'dbo.appointment_slots', N'public_id') IS NULL
BEGIN
    ALTER TABLE dbo.appointment_slots ADD public_id uniqueidentifier NULL;
    EXEC sys.sp_executesql N'UPDATE dbo.appointment_slots SET public_id=NEWID() WHERE public_id IS NULL;';
    EXEC sys.sp_executesql N'ALTER TABLE dbo.appointment_slots ALTER COLUMN public_id uniqueidentifier NOT NULL;';
END;
IF NOT EXISTS (SELECT 1 FROM sys.default_constraints WHERE parent_object_id=OBJECT_ID(N'dbo.appointment_slots') AND name=N'DF_slots_public_id')
    EXEC sys.sp_executesql N'ALTER TABLE dbo.appointment_slots ADD CONSTRAINT DF_slots_public_id DEFAULT NEWSEQUENTIALID() FOR public_id;';
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id=OBJECT_ID(N'dbo.appointment_slots') AND name=N'UQ_slots_public_id')
    EXEC sys.sp_executesql N'CREATE UNIQUE INDEX UQ_slots_public_id ON dbo.appointment_slots(public_id);';
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'dbo.appointment_slots') AND name = N'IX_slots_available')
    CREATE INDEX IX_slots_available
        ON dbo.appointment_slots(branch_id, service_date_local, doctor_id, status, starts_at_utc)
        INCLUDE (room_id, booking_opens_at_utc, booking_closes_at_utc, ends_at_utc);
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'dbo.appointment_slots') AND name = N'IX_slots_room_time')
    CREATE INDEX IX_slots_room_time ON dbo.appointment_slots(room_id, starts_at_utc, ends_at_utc);
GO

/*=============================================================================
  5. LỊCH HẸN, TIẾP NHẬN WALK-IN, LƯỢT KHÁM VÀ HÀNG ĐỢI
=============================================================================*/

IF OBJECT_ID(N'dbo.appointments', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.appointments
    (
        appointment_id        bigint IDENTITY(1,1) NOT NULL,
        public_id              uniqueidentifier NOT NULL CONSTRAINT DF_appointments_public_id DEFAULT NEWSEQUENTIALID(),
        appointment_code      varchar(40) NOT NULL,
        branch_id             bigint NOT NULL,
        slot_id               bigint NOT NULL,
        patient_id            bigint NOT NULL,
        doctor_id             bigint NOT NULL,
        service_id            bigint NOT NULL,
        booking_channel       varchar(20) NOT NULL,
        status                varchar(20) NOT NULL,
        scheduled_start_utc   datetime2(3) NOT NULL,
        scheduled_end_utc     datetime2(3) NOT NULL,
        hold_expires_at_utc   datetime2(3) NULL,
        chief_complaint       nvarchar(1000) NULL,
        patient_note          nvarchar(1000) NULL,
        internal_note         nvarchar(1000) NULL,
        booked_by_user_id     bigint NOT NULL,
        confirmed_by_user_id  bigint NULL,
        confirmed_at_utc      datetime2(3) NULL,
        cancelled_by_user_id  bigint NULL,
        cancelled_at_utc      datetime2(3) NULL,
        cancellation_reason   nvarchar(500) NULL,
        cancellation_source   varchar(20) NULL,
        created_at_utc        datetime2(3) NOT NULL CONSTRAINT DF_appointments_created DEFAULT SYSUTCDATETIME(),
        updated_at_utc        datetime2(3) NOT NULL CONSTRAINT DF_appointments_updated DEFAULT SYSUTCDATETIME(),
        occupies_slot          bit NOT NULL CONSTRAINT DF_appointments_occupies_slot DEFAULT (1),
        row_ver               rowversion NOT NULL,
        CONSTRAINT PK_appointments PRIMARY KEY CLUSTERED (appointment_id),
        CONSTRAINT FK_appointments_branch FOREIGN KEY (branch_id) REFERENCES dbo.branches(branch_id),
        CONSTRAINT FK_appointments_slot FOREIGN KEY (slot_id) REFERENCES dbo.appointment_slots(slot_id),
        CONSTRAINT FK_appointments_patient FOREIGN KEY (patient_id) REFERENCES dbo.patients(patient_id),
        CONSTRAINT FK_appointments_doctor FOREIGN KEY (doctor_id) REFERENCES dbo.doctors(doctor_id),
        CONSTRAINT FK_appointments_service FOREIGN KEY (service_id) REFERENCES dbo.services(service_id),
        CONSTRAINT FK_appointments_booker FOREIGN KEY (booked_by_user_id) REFERENCES dbo.users(user_id),
        CONSTRAINT FK_appointments_confirmer FOREIGN KEY (confirmed_by_user_id) REFERENCES dbo.users(user_id),
        CONSTRAINT FK_appointments_canceller FOREIGN KEY (cancelled_by_user_id) REFERENCES dbo.users(user_id),
        CONSTRAINT UQ_appointments_code UNIQUE (appointment_code),
        CONSTRAINT CK_appointments_channel CHECK (booking_channel IN ('ONLINE','PHONE','COUNTER')),
        CONSTRAINT CK_appointments_status CHECK (status IN
            ('PENDING','CONFIRMED','CHECKED_IN','IN_PROGRESS','COMPLETED','CANCELLED','NO_SHOW','EXPIRED')),
        CONSTRAINT CK_appointments_time CHECK (scheduled_end_utc > scheduled_start_utc),
        CONSTRAINT CK_appointments_hold CHECK
            ((status = 'PENDING' AND hold_expires_at_utc IS NOT NULL)
             OR (status <> 'PENDING' AND hold_expires_at_utc IS NULL)),
        CONSTRAINT CK_appointments_confirmed CHECK
            ((status IN ('CONFIRMED','CHECKED_IN','IN_PROGRESS','COMPLETED')
              AND confirmed_at_utc IS NOT NULL) OR status NOT IN ('CONFIRMED','CHECKED_IN','IN_PROGRESS','COMPLETED')),
        CONSTRAINT CK_appointments_cancelled CHECK
            ((status = 'CANCELLED' AND cancelled_at_utc IS NOT NULL
              AND cancelled_by_user_id IS NOT NULL AND cancellation_reason IS NOT NULL)
             OR status <> 'CANCELLED'),
        CONSTRAINT CK_appointments_occupies_slot CHECK
            ((status IN ('PENDING','CONFIRMED','CHECKED_IN','IN_PROGRESS') AND occupies_slot = 1)
             OR (status IN ('COMPLETED','CANCELLED','NO_SHOW','EXPIRED') AND occupies_slot = 0))
    );
END;
GO

IF COL_LENGTH(N'dbo.appointments', N'public_id') IS NULL
BEGIN
    ALTER TABLE dbo.appointments ADD public_id uniqueidentifier NULL;
    EXEC sys.sp_executesql N'UPDATE dbo.appointments SET public_id=NEWID() WHERE public_id IS NULL;';
    EXEC sys.sp_executesql N'ALTER TABLE dbo.appointments ALTER COLUMN public_id uniqueidentifier NOT NULL;';
END;
IF NOT EXISTS (SELECT 1 FROM sys.default_constraints WHERE parent_object_id=OBJECT_ID(N'dbo.appointments') AND name=N'DF_appointments_public_id')
    EXEC sys.sp_executesql N'ALTER TABLE dbo.appointments ADD CONSTRAINT DF_appointments_public_id DEFAULT NEWSEQUENTIALID() FOR public_id;';
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id=OBJECT_ID(N'dbo.appointments') AND name=N'UQ_appointments_public_id')
    EXEC sys.sp_executesql N'CREATE UNIQUE INDEX UQ_appointments_public_id ON dbo.appointments(public_id);';
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'dbo.appointments') AND name = N'UX_appointments_active_slot')
    CREATE UNIQUE INDEX UX_appointments_active_slot ON dbo.appointments(slot_id)
    WHERE occupies_slot = 1;
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'dbo.appointments') AND name = N'IX_appointments_patient_time')
    CREATE INDEX IX_appointments_patient_time
        ON dbo.appointments(patient_id, scheduled_start_utc, scheduled_end_utc, status);
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'dbo.appointments') AND name = N'IX_appointments_doctor_time')
    CREATE INDEX IX_appointments_doctor_time
        ON dbo.appointments(doctor_id, scheduled_start_utc, scheduled_end_utc, status);
GO

IF OBJECT_ID(N'dbo.appointment_status_history', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.appointment_status_history
    (
        appointment_status_history_id bigint IDENTITY(1,1) NOT NULL,
        appointment_id        bigint NOT NULL,
        old_status            varchar(20) NULL,
        new_status            varchar(20) NOT NULL,
        changed_by_user_id    bigint NULL,
        reason                nvarchar(500) NULL,
        changed_at_utc        datetime2(3) NOT NULL CONSTRAINT DF_appointment_history_changed DEFAULT SYSUTCDATETIME(),
        request_id            uniqueidentifier NULL,
        CONSTRAINT PK_appointment_status_history PRIMARY KEY CLUSTERED (appointment_status_history_id),
        CONSTRAINT FK_appointment_history_appointment FOREIGN KEY (appointment_id)
            REFERENCES dbo.appointments(appointment_id),
        CONSTRAINT FK_appointment_history_user FOREIGN KEY (changed_by_user_id) REFERENCES dbo.users(user_id)
    );
END;
GO

IF OBJECT_ID(N'dbo.appointment_reschedule_history', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.appointment_reschedule_history
    (
        appointment_reschedule_history_id bigint IDENTITY(1,1) NOT NULL,
        appointment_id       bigint NOT NULL,
        old_slot_id          bigint NOT NULL,
        new_slot_id          bigint NOT NULL,
        old_doctor_id        bigint NOT NULL,
        new_doctor_id        bigint NOT NULL,
        old_service_id       bigint NOT NULL,
        new_service_id       bigint NOT NULL,
        reason               nvarchar(500) NOT NULL,
        changed_by_user_id   bigint NOT NULL,
        changed_at_utc       datetime2(3) NOT NULL CONSTRAINT DF_reschedule_history_time DEFAULT SYSUTCDATETIME(),
        request_id           uniqueidentifier NULL,
        CONSTRAINT PK_appointment_reschedule_history PRIMARY KEY CLUSTERED (appointment_reschedule_history_id),
        CONSTRAINT FK_reschedule_history_appointment FOREIGN KEY (appointment_id) REFERENCES dbo.appointments(appointment_id),
        CONSTRAINT FK_reschedule_history_old_slot FOREIGN KEY (old_slot_id) REFERENCES dbo.appointment_slots(slot_id),
        CONSTRAINT FK_reschedule_history_new_slot FOREIGN KEY (new_slot_id) REFERENCES dbo.appointment_slots(slot_id),
        CONSTRAINT FK_reschedule_history_old_doctor FOREIGN KEY (old_doctor_id) REFERENCES dbo.doctors(doctor_id),
        CONSTRAINT FK_reschedule_history_new_doctor FOREIGN KEY (new_doctor_id) REFERENCES dbo.doctors(doctor_id),
        CONSTRAINT FK_reschedule_history_old_service FOREIGN KEY (old_service_id) REFERENCES dbo.services(service_id),
        CONSTRAINT FK_reschedule_history_new_service FOREIGN KEY (new_service_id) REFERENCES dbo.services(service_id),
        CONSTRAINT FK_reschedule_history_user FOREIGN KEY (changed_by_user_id) REFERENCES dbo.users(user_id),
        CONSTRAINT CK_reschedule_history_slots CHECK (old_slot_id <> new_slot_id)
    );
END;
GO

IF OBJECT_ID(N'dbo.queue_sessions', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.queue_sessions
    (
        queue_session_id   bigint IDENTITY(1,1) NOT NULL,
        public_id           uniqueidentifier NOT NULL CONSTRAINT DF_queue_sessions_public_id DEFAULT NEWSEQUENTIALID(),
        branch_id          bigint NOT NULL,
        queue_date_local   date NOT NULL,
        queue_type         varchar(20) NOT NULL CONSTRAINT DF_queue_sessions_type DEFAULT ('GENERAL'),
        prefix             varchar(10) NOT NULL CONSTRAINT DF_queue_sessions_prefix DEFAULT ('A'),
        last_number        int NOT NULL CONSTRAINT DF_queue_sessions_number DEFAULT (0),
        status             varchar(20) NOT NULL CONSTRAINT DF_queue_sessions_status DEFAULT ('OPEN'),
        opened_at_utc      datetime2(3) NOT NULL CONSTRAINT DF_queue_sessions_opened DEFAULT SYSUTCDATETIME(),
        closed_at_utc      datetime2(3) NULL,
        row_ver            rowversion NOT NULL,
        CONSTRAINT PK_queue_sessions PRIMARY KEY CLUSTERED (queue_session_id),
        CONSTRAINT UX_queue_sessions_public_id UNIQUE (public_id),
        CONSTRAINT FK_queue_sessions_branch FOREIGN KEY (branch_id) REFERENCES dbo.branches(branch_id),
        CONSTRAINT UQ_queue_sessions UNIQUE (branch_id, queue_date_local, queue_type),
        CONSTRAINT CK_queue_sessions_type CHECK (queue_type IN ('GENERAL','PRIORITY','LAB','PHARMACY')),
        CONSTRAINT CK_queue_sessions_status CHECK (status IN ('OPEN','CLOSED')),
        CONSTRAINT CK_queue_sessions_number CHECK (last_number >= 0)
    );
END;
GO

IF COL_LENGTH(N'dbo.queue_sessions', N'public_id') IS NULL
    ALTER TABLE dbo.queue_sessions ADD public_id uniqueidentifier NULL;
IF EXISTS (SELECT 1 FROM sys.columns WHERE object_id=OBJECT_ID(N'dbo.queue_sessions') AND name=N'public_id' AND is_nullable=1)
BEGIN
    EXEC sys.sp_executesql N'UPDATE dbo.queue_sessions SET public_id=NEWID() WHERE public_id IS NULL;';
    EXEC sys.sp_executesql N'ALTER TABLE dbo.queue_sessions ALTER COLUMN public_id uniqueidentifier NOT NULL;';
END;
IF NOT EXISTS (SELECT 1 FROM sys.default_constraints WHERE parent_object_id=OBJECT_ID(N'dbo.queue_sessions') AND name=N'DF_queue_sessions_public_id')
    ALTER TABLE dbo.queue_sessions ADD CONSTRAINT DF_queue_sessions_public_id DEFAULT NEWSEQUENTIALID() FOR public_id;
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id=OBJECT_ID(N'dbo.queue_sessions') AND name=N'UX_queue_sessions_public_id')
    CREATE UNIQUE INDEX UX_queue_sessions_public_id ON dbo.queue_sessions(public_id);
GO

IF OBJECT_ID(N'dbo.encounters', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.encounters
    (
        encounter_id            bigint IDENTITY(1,1) NOT NULL,
        public_id                uniqueidentifier NOT NULL CONSTRAINT DF_encounters_public_id DEFAULT NEWSEQUENTIALID(),
        encounter_code          varchar(40) NOT NULL,
        appointment_id          bigint NULL,
        branch_id               bigint NOT NULL,
        patient_id              bigint NOT NULL,
        attending_doctor_id     bigint NOT NULL,
        room_id                 bigint NULL,
        encounter_source        varchar(20) NOT NULL,
        status                  varchar(20) NOT NULL CONSTRAINT DF_encounters_status DEFAULT ('WAITING'),
        arrived_at_utc          datetime2(3) NOT NULL,
        started_at_utc          datetime2(3) NULL,
        completed_at_utc        datetime2(3) NULL,
        signed_at_utc           datetime2(3) NULL,
        signed_by_user_id       bigint NULL,
        cancelled_at_utc        datetime2(3) NULL,
        cancelled_by_user_id    bigint NULL,
        cancellation_reason     nvarchar(500) NULL,
        chief_complaint         nvarchar(1000) NULL,
        history_of_present_illness nvarchar(max) NULL,
        physical_examination    nvarchar(max) NULL,
        clinical_assessment     nvarchar(max) NULL,
        treatment_plan          nvarchar(max) NULL,
        follow_up_instructions  nvarchar(max) NULL,
        follow_up_date          date NULL,
        created_by_user_id      bigint NOT NULL,
        created_at_utc          datetime2(3) NOT NULL CONSTRAINT DF_encounters_created DEFAULT SYSUTCDATETIME(),
        updated_at_utc          datetime2(3) NOT NULL CONSTRAINT DF_encounters_updated DEFAULT SYSUTCDATETIME(),
        occupies_appointment    bit NOT NULL CONSTRAINT DF_encounters_occupies_appointment DEFAULT (1),
        is_in_progress          bit NOT NULL CONSTRAINT DF_encounters_in_progress DEFAULT (0),
        row_ver                 rowversion NOT NULL,
        CONSTRAINT PK_encounters PRIMARY KEY CLUSTERED (encounter_id),
        CONSTRAINT UX_encounters_public_id UNIQUE (public_id),
        CONSTRAINT FK_encounters_appointment FOREIGN KEY (appointment_id) REFERENCES dbo.appointments(appointment_id),
        CONSTRAINT FK_encounters_branch FOREIGN KEY (branch_id) REFERENCES dbo.branches(branch_id),
        CONSTRAINT FK_encounters_patient FOREIGN KEY (patient_id) REFERENCES dbo.patients(patient_id),
        CONSTRAINT FK_encounters_doctor FOREIGN KEY (attending_doctor_id) REFERENCES dbo.doctors(doctor_id),
        CONSTRAINT FK_encounters_room FOREIGN KEY (room_id) REFERENCES dbo.rooms(room_id),
        CONSTRAINT FK_encounters_signer FOREIGN KEY (signed_by_user_id) REFERENCES dbo.users(user_id),
        CONSTRAINT FK_encounters_canceller FOREIGN KEY (cancelled_by_user_id) REFERENCES dbo.users(user_id),
        CONSTRAINT FK_encounters_creator FOREIGN KEY (created_by_user_id) REFERENCES dbo.users(user_id),
        CONSTRAINT UQ_encounters_code UNIQUE (encounter_code),
        CONSTRAINT CK_encounters_source CHECK (encounter_source IN ('APPOINTMENT','WALK_IN')),
        CONSTRAINT CK_encounters_source_appointment CHECK
            ((encounter_source = 'APPOINTMENT' AND appointment_id IS NOT NULL)
             OR (encounter_source = 'WALK_IN' AND appointment_id IS NULL)),
        CONSTRAINT CK_encounters_status CHECK (status IN ('WAITING','IN_PROGRESS','COMPLETED','SIGNED','CANCELLED')),
        CONSTRAINT CK_encounters_started CHECK
            ((status IN ('IN_PROGRESS','COMPLETED','SIGNED') AND started_at_utc IS NOT NULL)
             OR status NOT IN ('IN_PROGRESS','COMPLETED','SIGNED')),
        CONSTRAINT CK_encounters_completed CHECK
            ((status IN ('COMPLETED','SIGNED') AND completed_at_utc IS NOT NULL)
             OR status NOT IN ('COMPLETED','SIGNED')),
        CONSTRAINT CK_encounters_signed CHECK
            ((status = 'SIGNED' AND signed_at_utc IS NOT NULL AND signed_by_user_id IS NOT NULL)
             OR status <> 'SIGNED'),
        CONSTRAINT CK_encounters_cancelled CHECK
            ((status = 'CANCELLED' AND cancelled_at_utc IS NOT NULL
              AND cancelled_by_user_id IS NOT NULL AND cancellation_reason IS NOT NULL)
             OR status <> 'CANCELLED'),
        CONSTRAINT CK_encounters_occupies_appointment CHECK
            ((status = 'CANCELLED' AND occupies_appointment = 0)
             OR (status <> 'CANCELLED' AND occupies_appointment = 1)),
        CONSTRAINT CK_encounters_in_progress CHECK
            ((status = 'IN_PROGRESS' AND is_in_progress = 1)
             OR (status <> 'IN_PROGRESS' AND is_in_progress = 0))
    );
END;
GO

IF COL_LENGTH(N'dbo.encounters', N'public_id') IS NULL
    ALTER TABLE dbo.encounters ADD public_id uniqueidentifier NULL;
IF EXISTS (SELECT 1 FROM sys.columns WHERE object_id=OBJECT_ID(N'dbo.encounters') AND name=N'public_id' AND is_nullable=1)
BEGIN
    EXEC sys.sp_executesql N'UPDATE dbo.encounters SET public_id=NEWID() WHERE public_id IS NULL;';
    EXEC sys.sp_executesql N'ALTER TABLE dbo.encounters ALTER COLUMN public_id uniqueidentifier NOT NULL;';
END;
IF NOT EXISTS (SELECT 1 FROM sys.default_constraints WHERE parent_object_id=OBJECT_ID(N'dbo.encounters') AND name=N'DF_encounters_public_id')
    ALTER TABLE dbo.encounters ADD CONSTRAINT DF_encounters_public_id DEFAULT NEWSEQUENTIALID() FOR public_id;
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id=OBJECT_ID(N'dbo.encounters') AND name=N'UX_encounters_public_id')
    CREATE UNIQUE INDEX UX_encounters_public_id ON dbo.encounters(public_id);
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'dbo.encounters') AND name = N'UX_encounters_active_appointment')
    CREATE UNIQUE INDEX UX_encounters_active_appointment ON dbo.encounters(appointment_id)
    WHERE appointment_id IS NOT NULL AND occupies_appointment = 1;
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'dbo.encounters') AND name = N'IX_encounters_patient')
    CREATE INDEX IX_encounters_patient ON dbo.encounters(patient_id, arrived_at_utc DESC)
    INCLUDE (encounter_code, branch_id, attending_doctor_id, status);
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'dbo.encounters') AND name = N'UX_encounters_doctor_in_progress')
    CREATE UNIQUE INDEX UX_encounters_doctor_in_progress ON dbo.encounters(attending_doctor_id)
    WHERE is_in_progress = 1;
IF EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'dbo.encounters') AND name = N'UX_encounters_room_in_progress')
    DROP INDEX UX_encounters_room_in_progress ON dbo.encounters;
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'dbo.encounters') AND name = N'IX_encounters_room_in_progress')
    CREATE INDEX IX_encounters_room_in_progress ON dbo.encounters(room_id)
    WHERE is_in_progress = 1 AND room_id IS NOT NULL;
GO

/* Walk-in giữ cùng công suất slot với các kênh đặt lịch, không tạo lịch hẹn giả. */
IF COL_LENGTH(N'dbo.appointment_slots', N'walk_in_encounter_id') IS NULL
    ALTER TABLE dbo.appointment_slots ADD walk_in_encounter_id bigint NULL;
GO
IF NOT EXISTS (SELECT 1 FROM sys.foreign_keys WHERE parent_object_id=OBJECT_ID(N'dbo.appointment_slots') AND name=N'FK_slots_walk_in_encounter')
    ALTER TABLE dbo.appointment_slots ADD CONSTRAINT FK_slots_walk_in_encounter
        FOREIGN KEY (walk_in_encounter_id) REFERENCES dbo.encounters(encounter_id);
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id=OBJECT_ID(N'dbo.appointment_slots') AND name=N'UX_slots_walk_in_encounter')
    CREATE UNIQUE INDEX UX_slots_walk_in_encounter ON dbo.appointment_slots(walk_in_encounter_id)
    WHERE walk_in_encounter_id IS NOT NULL;
GO

IF OBJECT_ID(N'dbo.encounter_staff_assignments', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.encounter_staff_assignments
    (
        encounter_staff_assignment_id bigint IDENTITY(1,1) NOT NULL,
        encounter_id       bigint NOT NULL,
        employee_id        bigint NOT NULL,
        assignment_role    varchar(30) NOT NULL,
        assigned_at_utc    datetime2(3) NOT NULL CONSTRAINT DF_encounter_staff_assigned DEFAULT SYSUTCDATETIME(),
        ended_at_utc       datetime2(3) NULL,
        active_marker      AS (CASE WHEN ended_at_utc IS NULL THEN CONVERT(tinyint, 1) END) PERSISTED,
        CONSTRAINT PK_encounter_staff_assignments PRIMARY KEY CLUSTERED (encounter_staff_assignment_id),
        CONSTRAINT FK_encounter_staff_encounter FOREIGN KEY (encounter_id) REFERENCES dbo.encounters(encounter_id),
        CONSTRAINT FK_encounter_staff_employee FOREIGN KEY (employee_id) REFERENCES dbo.employees(employee_id),
        CONSTRAINT CK_encounter_staff_role CHECK (assignment_role IN ('ATTENDING_DOCTOR','NURSE','ASSISTANT','TECHNICIAN')),
        CONSTRAINT CK_encounter_staff_time CHECK (ended_at_utc IS NULL OR ended_at_utc >= assigned_at_utc)
    );
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'dbo.encounter_staff_assignments') AND name = N'UX_encounter_staff_active')
    CREATE UNIQUE INDEX UX_encounter_staff_active
    ON dbo.encounter_staff_assignments(encounter_id, employee_id, assignment_role)
    WHERE ended_at_utc IS NULL;
GO

IF OBJECT_ID(N'dbo.queue_tickets', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.queue_tickets
    (
        queue_ticket_id     bigint IDENTITY(1,1) NOT NULL,
        public_id            uniqueidentifier NOT NULL CONSTRAINT DF_queue_tickets_public_id DEFAULT NEWSEQUENTIALID(),
        queue_session_id    bigint NOT NULL,
        encounter_id        bigint NOT NULL,
        queue_number        int NOT NULL,
        display_number      varchar(20) NOT NULL,
        priority_level      tinyint NOT NULL CONSTRAINT DF_queue_tickets_priority DEFAULT (0),
        status              varchar(20) NOT NULL CONSTRAINT DF_queue_tickets_status DEFAULT ('WAITING'),
        issued_at_utc       datetime2(3) NOT NULL CONSTRAINT DF_queue_tickets_issued DEFAULT SYSUTCDATETIME(),
        called_at_utc       datetime2(3) NULL,
        service_started_at_utc datetime2(3) NULL,
        completed_at_utc    datetime2(3) NULL,
        called_by_user_id   bigint NULL,
        notes               nvarchar(500) NULL,
        row_ver             rowversion NOT NULL,
        CONSTRAINT PK_queue_tickets PRIMARY KEY CLUSTERED (queue_ticket_id),
        CONSTRAINT UX_queue_tickets_public_id UNIQUE (public_id),
        CONSTRAINT FK_queue_tickets_session FOREIGN KEY (queue_session_id) REFERENCES dbo.queue_sessions(queue_session_id),
        CONSTRAINT FK_queue_tickets_encounter FOREIGN KEY (encounter_id) REFERENCES dbo.encounters(encounter_id),
        CONSTRAINT FK_queue_tickets_caller FOREIGN KEY (called_by_user_id) REFERENCES dbo.users(user_id),
        CONSTRAINT UQ_queue_tickets_number UNIQUE (queue_session_id, queue_number),
        CONSTRAINT UQ_queue_tickets_encounter UNIQUE (encounter_id),
        CONSTRAINT CK_queue_tickets_priority CHECK (priority_level BETWEEN 0 AND 9),
        CONSTRAINT CK_queue_tickets_status CHECK (status IN ('WAITING','CALLED','SERVING','COMPLETED','SKIPPED','CANCELLED'))
    );
END;
GO

IF COL_LENGTH(N'dbo.queue_tickets', N'public_id') IS NULL
    ALTER TABLE dbo.queue_tickets ADD public_id uniqueidentifier NULL;
IF EXISTS (SELECT 1 FROM sys.columns WHERE object_id=OBJECT_ID(N'dbo.queue_tickets') AND name=N'public_id' AND is_nullable=1)
BEGIN
    EXEC sys.sp_executesql N'UPDATE dbo.queue_tickets SET public_id=NEWID() WHERE public_id IS NULL;';
    EXEC sys.sp_executesql N'ALTER TABLE dbo.queue_tickets ALTER COLUMN public_id uniqueidentifier NOT NULL;';
END;
IF NOT EXISTS (SELECT 1 FROM sys.default_constraints WHERE parent_object_id=OBJECT_ID(N'dbo.queue_tickets') AND name=N'DF_queue_tickets_public_id')
    ALTER TABLE dbo.queue_tickets ADD CONSTRAINT DF_queue_tickets_public_id DEFAULT NEWSEQUENTIALID() FOR public_id;
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id=OBJECT_ID(N'dbo.queue_tickets') AND name=N'UX_queue_tickets_public_id')
    CREATE UNIQUE INDEX UX_queue_tickets_public_id ON dbo.queue_tickets(public_id);
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'dbo.queue_tickets') AND name = N'IX_queue_tickets_next')
    CREATE INDEX IX_queue_tickets_next
    ON dbo.queue_tickets(queue_session_id, status, priority_level DESC, issued_at_utc, queue_number)
    INCLUDE (encounter_id, display_number);
GO

/* A printed arrival number exists before a patient record or encounter is selected. */
IF OBJECT_ID(N'dbo.reception_arrivals', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.reception_arrivals
    (
        arrival_id           bigint IDENTITY(1,1) NOT NULL,
        public_id            uniqueidentifier NOT NULL CONSTRAINT DF_reception_arrivals_public DEFAULT NEWSEQUENTIALID(),
        queue_session_id     bigint NOT NULL,
        queue_number         int NOT NULL,
        arrival_channel      varchar(10) NOT NULL,
        channel_number       int NOT NULL,
        call_order           bigint NOT NULL,
        call_count           int NOT NULL CONSTRAINT DF_reception_arrivals_call_count DEFAULT (0),
        display_number       varchar(20) NOT NULL,
        appointment_id       bigint NULL,
        patient_id           bigint NULL,
        encounter_id         bigint NULL,
        display_name         nvarchar(200) NOT NULL,
        identity_last4       varchar(4) NULL,
        status               varchar(20) NOT NULL CONSTRAINT DF_reception_arrivals_status DEFAULT ('WAITING'),
        idempotency_key      uniqueidentifier NOT NULL,
        request_hash         binary(32) NOT NULL,
        registration_key     uniqueidentifier NULL,
        registration_hash    binary(32) NULL,
        arrived_at_utc       datetime2(3) NOT NULL CONSTRAINT DF_reception_arrivals_arrived DEFAULT SYSUTCDATETIME(),
        called_at_utc        datetime2(3) NULL,
        registered_at_utc    datetime2(3) NULL,
        created_by_user_id   bigint NOT NULL,
        called_by_user_id    bigint NULL,
        row_ver              rowversion NOT NULL,
        CONSTRAINT PK_reception_arrivals PRIMARY KEY CLUSTERED (arrival_id),
        CONSTRAINT UQ_reception_arrivals_public UNIQUE (public_id),
        CONSTRAINT UQ_reception_arrivals_number UNIQUE (queue_session_id,queue_number),
        CONSTRAINT UQ_reception_arrivals_channel_number UNIQUE (queue_session_id,arrival_channel,channel_number),
        CONSTRAINT UQ_reception_arrivals_idempotency UNIQUE (idempotency_key),
        CONSTRAINT FK_reception_arrivals_session FOREIGN KEY (queue_session_id) REFERENCES dbo.queue_sessions(queue_session_id),
        CONSTRAINT FK_reception_arrivals_appointment FOREIGN KEY (appointment_id) REFERENCES dbo.appointments(appointment_id),
        CONSTRAINT FK_reception_arrivals_patient FOREIGN KEY (patient_id) REFERENCES dbo.patients(patient_id),
        CONSTRAINT FK_reception_arrivals_encounter FOREIGN KEY (encounter_id) REFERENCES dbo.encounters(encounter_id),
        CONSTRAINT FK_reception_arrivals_creator FOREIGN KEY (created_by_user_id) REFERENCES dbo.users(user_id),
        CONSTRAINT FK_reception_arrivals_caller FOREIGN KEY (called_by_user_id) REFERENCES dbo.users(user_id),
        CONSTRAINT CK_reception_arrivals_status CHECK (status IN ('WAITING','CALLED','REGISTERED','CANCELLED')),
        CONSTRAINT CK_reception_arrivals_channel CHECK (arrival_channel IN ('DIRECT','ONLINE')),
        CONSTRAINT CK_reception_arrivals_registered CHECK
            ((status='REGISTERED' AND encounter_id IS NOT NULL AND registered_at_utc IS NOT NULL)
             OR (status<>'REGISTERED' AND encounter_id IS NULL AND registered_at_utc IS NULL))
    );
END;
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id=OBJECT_ID(N'dbo.reception_arrivals') AND name=N'UX_reception_arrivals_appointment_active')
    CREATE UNIQUE INDEX UX_reception_arrivals_appointment_active ON dbo.reception_arrivals(appointment_id)
    WHERE appointment_id IS NOT NULL AND status<>'CANCELLED';
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id=OBJECT_ID(N'dbo.reception_arrivals') AND name=N'IX_reception_arrivals_next')
    CREATE INDEX IX_reception_arrivals_next ON dbo.reception_arrivals(queue_session_id,arrival_channel,status,call_order);
GO

/*=============================================================================
  6. HỒ SƠ KHÁM, CHỈ SỐ SINH TỒN, CHẨN ĐOÁN VÀ KẾT QUẢ DỊCH VỤ
=============================================================================*/

IF OBJECT_ID(N'dbo.encounter_vital_signs', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.encounter_vital_signs
    (
        vital_sign_id         bigint IDENTITY(1,1) NOT NULL,
        public_id             uniqueidentifier NOT NULL CONSTRAINT DF_vitals_public_id DEFAULT NEWSEQUENTIALID(),
        encounter_id          bigint NOT NULL,
        measured_at_utc       datetime2(3) NOT NULL CONSTRAINT DF_vitals_measured DEFAULT SYSUTCDATETIME(),
        temperature_c         decimal(4,1) NULL,
        pulse_bpm             smallint NULL,
        respiratory_rate_bpm  smallint NULL,
        systolic_bp_mmhg      smallint NULL,
        diastolic_bp_mmhg     smallint NULL,
        spo2_percent          decimal(5,2) NULL,
        height_cm             decimal(6,2) NULL,
        weight_kg             decimal(6,2) NULL,
        bmi                   AS
            (CASE WHEN height_cm > 0 AND weight_kg IS NOT NULL
                  THEN CONVERT(decimal(6,2), weight_kg / POWER(height_cm / CONVERT(decimal(12,4),100), 2)) END) PERSISTED,
        pain_score            tinyint NULL,
        notes                 nvarchar(500) NULL,
        measured_by_user_id   bigint NOT NULL,
        created_at_utc        datetime2(3) NOT NULL CONSTRAINT DF_vitals_created DEFAULT SYSUTCDATETIME(),
        row_ver               rowversion NOT NULL,
        CONSTRAINT PK_encounter_vital_signs PRIMARY KEY CLUSTERED (vital_sign_id),
        CONSTRAINT UX_vitals_public_id UNIQUE (public_id),
        CONSTRAINT FK_vitals_encounter FOREIGN KEY (encounter_id) REFERENCES dbo.encounters(encounter_id),
        CONSTRAINT FK_vitals_user FOREIGN KEY (measured_by_user_id) REFERENCES dbo.users(user_id),
        CONSTRAINT CK_vitals_temperature CHECK (temperature_c IS NULL OR temperature_c BETWEEN 25 AND 45),
        CONSTRAINT CK_vitals_pulse CHECK (pulse_bpm IS NULL OR pulse_bpm BETWEEN 10 AND 300),
        CONSTRAINT CK_vitals_respiration CHECK (respiratory_rate_bpm IS NULL OR respiratory_rate_bpm BETWEEN 1 AND 100),
        CONSTRAINT CK_vitals_systolic CHECK (systolic_bp_mmhg IS NULL OR systolic_bp_mmhg BETWEEN 30 AND 300),
        CONSTRAINT CK_vitals_diastolic CHECK (diastolic_bp_mmhg IS NULL OR diastolic_bp_mmhg BETWEEN 20 AND 200),
        CONSTRAINT CK_vitals_bp_order CHECK
            (systolic_bp_mmhg IS NULL OR diastolic_bp_mmhg IS NULL OR systolic_bp_mmhg > diastolic_bp_mmhg),
        CONSTRAINT CK_vitals_spo2 CHECK (spo2_percent IS NULL OR spo2_percent BETWEEN 0 AND 100),
        CONSTRAINT CK_vitals_height CHECK (height_cm IS NULL OR height_cm BETWEEN 20 AND 300),
        CONSTRAINT CK_vitals_weight CHECK (weight_kg IS NULL OR weight_kg BETWEEN 0.2 AND 500),
        CONSTRAINT CK_vitals_pain CHECK (pain_score IS NULL OR pain_score BETWEEN 0 AND 10)
    );
END;
GO

IF COL_LENGTH(N'dbo.encounter_vital_signs', N'public_id') IS NULL
    ALTER TABLE dbo.encounter_vital_signs ADD public_id uniqueidentifier NULL;
IF EXISTS (SELECT 1 FROM sys.columns WHERE object_id=OBJECT_ID(N'dbo.encounter_vital_signs') AND name=N'public_id' AND is_nullable=1)
BEGIN
    EXEC sys.sp_executesql N'UPDATE dbo.encounter_vital_signs SET public_id=NEWID() WHERE public_id IS NULL;';
    EXEC sys.sp_executesql N'ALTER TABLE dbo.encounter_vital_signs ALTER COLUMN public_id uniqueidentifier NOT NULL;';
END;
IF NOT EXISTS (SELECT 1 FROM sys.default_constraints WHERE parent_object_id=OBJECT_ID(N'dbo.encounter_vital_signs') AND name=N'DF_vitals_public_id')
    ALTER TABLE dbo.encounter_vital_signs ADD CONSTRAINT DF_vitals_public_id DEFAULT NEWSEQUENTIALID() FOR public_id;
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id=OBJECT_ID(N'dbo.encounter_vital_signs') AND name=N'UX_vitals_public_id')
    CREATE UNIQUE INDEX UX_vitals_public_id ON dbo.encounter_vital_signs(public_id);
GO

IF OBJECT_ID(N'dbo.diagnosis_catalog', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.diagnosis_catalog
    (
        diagnosis_catalog_id bigint IDENTITY(1,1) NOT NULL,
        coding_system        varchar(20) NOT NULL CONSTRAINT DF_diagnosis_system DEFAULT ('ICD10'),
        diagnosis_code       varchar(30) NOT NULL,
        diagnosis_name       nvarchar(500) NOT NULL,
        is_active            bit NOT NULL CONSTRAINT DF_diagnosis_active DEFAULT (1),
        CONSTRAINT PK_diagnosis_catalog PRIMARY KEY CLUSTERED (diagnosis_catalog_id),
        CONSTRAINT UQ_diagnosis_catalog UNIQUE (coding_system, diagnosis_code)
    );
END;
GO

IF OBJECT_ID(N'dbo.encounter_diagnoses', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.encounter_diagnoses
    (
        encounter_diagnosis_id bigint IDENTITY(1,1) NOT NULL,
        public_id               uniqueidentifier NOT NULL CONSTRAINT DF_encounter_diagnoses_public_id DEFAULT NEWSEQUENTIALID(),
        encounter_id           bigint NOT NULL,
        diagnosis_catalog_id   bigint NULL,
        diagnosis_code_snapshot varchar(30) NOT NULL,
        diagnosis_name_snapshot nvarchar(500) NOT NULL,
        diagnosis_type         varchar(20) NOT NULL CONSTRAINT DF_encounter_diagnosis_type DEFAULT ('FINAL'),
        is_primary             bit NOT NULL CONSTRAINT DF_encounter_diagnosis_primary DEFAULT (0),
        notes                  nvarchar(1000) NULL,
        recorded_by_user_id    bigint NOT NULL,
        created_at_utc         datetime2(3) NOT NULL CONSTRAINT DF_encounter_diagnosis_created DEFAULT SYSUTCDATETIME(),
        primary_encounter_id   AS (CASE WHEN is_primary = 1 THEN encounter_id END) PERSISTED,
        row_ver                rowversion NOT NULL,
        CONSTRAINT PK_encounter_diagnoses PRIMARY KEY CLUSTERED (encounter_diagnosis_id),
        CONSTRAINT UX_encounter_diagnoses_public_id UNIQUE (public_id),
        CONSTRAINT FK_encounter_diagnosis_encounter FOREIGN KEY (encounter_id) REFERENCES dbo.encounters(encounter_id),
        CONSTRAINT FK_encounter_diagnosis_catalog FOREIGN KEY (diagnosis_catalog_id)
            REFERENCES dbo.diagnosis_catalog(diagnosis_catalog_id),
        CONSTRAINT FK_encounter_diagnosis_user FOREIGN KEY (recorded_by_user_id) REFERENCES dbo.users(user_id),
        CONSTRAINT UQ_encounter_diagnosis_code UNIQUE (encounter_id, diagnosis_code_snapshot),
        CONSTRAINT CK_encounter_diagnosis_type CHECK (diagnosis_type IN ('PROVISIONAL','DIFFERENTIAL','FINAL'))
    );
END;
GO

IF COL_LENGTH(N'dbo.encounter_diagnoses', N'public_id') IS NULL
    ALTER TABLE dbo.encounter_diagnoses ADD public_id uniqueidentifier NULL;
IF EXISTS (SELECT 1 FROM sys.columns WHERE object_id=OBJECT_ID(N'dbo.encounter_diagnoses') AND name=N'public_id' AND is_nullable=1)
BEGIN
    EXEC sys.sp_executesql N'UPDATE dbo.encounter_diagnoses SET public_id=NEWID() WHERE public_id IS NULL;';
    EXEC sys.sp_executesql N'ALTER TABLE dbo.encounter_diagnoses ALTER COLUMN public_id uniqueidentifier NOT NULL;';
END;
IF NOT EXISTS (SELECT 1 FROM sys.default_constraints WHERE parent_object_id=OBJECT_ID(N'dbo.encounter_diagnoses') AND name=N'DF_encounter_diagnoses_public_id')
    ALTER TABLE dbo.encounter_diagnoses ADD CONSTRAINT DF_encounter_diagnoses_public_id DEFAULT NEWSEQUENTIALID() FOR public_id;
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id=OBJECT_ID(N'dbo.encounter_diagnoses') AND name=N'UX_encounter_diagnoses_public_id')
    CREATE UNIQUE INDEX UX_encounter_diagnoses_public_id ON dbo.encounter_diagnoses(public_id);
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'dbo.encounter_diagnoses') AND name = N'UX_encounter_primary_diagnosis')
    CREATE UNIQUE INDEX UX_encounter_primary_diagnosis
    ON dbo.encounter_diagnoses(encounter_id) WHERE is_primary = 1;
GO

IF OBJECT_ID(N'dbo.encounter_services', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.encounter_services
    (
        encounter_service_id bigint IDENTITY(1,1) NOT NULL,
        public_id             uniqueidentifier NOT NULL CONSTRAINT DF_encounter_services_public_id DEFAULT NEWSEQUENTIALID(),
        encounter_id         bigint NOT NULL,
        service_id           bigint NOT NULL,
        service_code_snapshot varchar(30) NOT NULL,
        service_name_snapshot nvarchar(200) NOT NULL,
        service_type_snapshot varchar(30) NOT NULL,
        requires_prepayment  bit NOT NULL CONSTRAINT DF_encounter_services_prepayment DEFAULT (0),
        result_schema_snapshot_json nvarchar(max) NULL,
        result_schema_snapshot_captured bit NOT NULL
            CONSTRAINT DF_encounter_services_result_schema_captured DEFAULT (0),
        quantity             decimal(12,3) NOT NULL CONSTRAINT DF_encounter_services_quantity DEFAULT (1),
        unit_price_snapshot  decimal(19,2) NOT NULL,
        discount_amount      decimal(19,2) NOT NULL CONSTRAINT DF_encounter_services_discount DEFAULT (0),
        status               varchar(20) NOT NULL CONSTRAINT DF_encounter_services_status DEFAULT ('ORDERED'),
        ordered_by_user_id   bigint NOT NULL,
        ordered_at_utc       datetime2(3) NOT NULL CONSTRAINT DF_encounter_services_ordered DEFAULT SYSUTCDATETIME(),
        performed_by_user_id bigint NULL,
        performed_at_utc     datetime2(3) NULL,
        cancelled_by_user_id bigint NULL,
        cancelled_at_utc     datetime2(3) NULL,
        cancellation_reason  nvarchar(500) NULL,
        notes                nvarchar(1000) NULL,
        line_amount          AS CONVERT(decimal(19,2), ROUND(quantity * unit_price_snapshot - discount_amount, 2)) PERSISTED,
        row_ver              rowversion NOT NULL,
        CONSTRAINT PK_encounter_services PRIMARY KEY CLUSTERED (encounter_service_id),
        CONSTRAINT UX_encounter_services_public_id UNIQUE (public_id),
        CONSTRAINT FK_encounter_services_encounter FOREIGN KEY (encounter_id) REFERENCES dbo.encounters(encounter_id),
        CONSTRAINT FK_encounter_services_service FOREIGN KEY (service_id) REFERENCES dbo.services(service_id),
        CONSTRAINT FK_encounter_services_orderer FOREIGN KEY (ordered_by_user_id) REFERENCES dbo.users(user_id),
        CONSTRAINT FK_encounter_services_performer FOREIGN KEY (performed_by_user_id) REFERENCES dbo.users(user_id),
        CONSTRAINT FK_encounter_services_canceller FOREIGN KEY (cancelled_by_user_id) REFERENCES dbo.users(user_id),
        CONSTRAINT CK_encounter_services_quantity CHECK (quantity > 0),
        CONSTRAINT CK_encounter_services_price CHECK (unit_price_snapshot >= 0),
        CONSTRAINT CK_encounter_services_discount CHECK
            (discount_amount >= 0 AND discount_amount <= quantity * unit_price_snapshot),
        CONSTRAINT CK_encounter_services_status CHECK (status IN ('ORDERED','IN_PROGRESS','COMPLETED','CANCELLED')),
        CONSTRAINT CK_encounter_services_result_schema CHECK
            (result_schema_snapshot_json IS NULL OR ISJSON(result_schema_snapshot_json) = 1),
        CONSTRAINT CK_encounter_services_result_schema_captured CHECK
            ((result_schema_snapshot_captured=0 AND result_schema_snapshot_json IS NULL)
             OR result_schema_snapshot_captured=1),
        CONSTRAINT CK_encounter_services_performed CHECK
            ((status = 'COMPLETED' AND performed_by_user_id IS NOT NULL AND performed_at_utc IS NOT NULL)
             OR status <> 'COMPLETED'),
        CONSTRAINT CK_encounter_services_cancelled CHECK
            ((status = 'CANCELLED' AND cancelled_by_user_id IS NOT NULL
              AND cancelled_at_utc IS NOT NULL AND cancellation_reason IS NOT NULL)
             OR status <> 'CANCELLED')
    );
END;
GO

IF COL_LENGTH(N'dbo.encounter_services', N'requires_prepayment') IS NULL
    ALTER TABLE dbo.encounter_services ADD requires_prepayment bit NOT NULL
        CONSTRAINT DF_encounter_services_prepayment DEFAULT (0) WITH VALUES;
GO

IF COL_LENGTH(N'dbo.encounter_services',N'result_schema_snapshot_json') IS NULL
    ALTER TABLE dbo.encounter_services ADD result_schema_snapshot_json nvarchar(max) NULL;
GO
IF COL_LENGTH(N'dbo.encounter_services',N'result_schema_snapshot_captured') IS NULL
    ALTER TABLE dbo.encounter_services ADD result_schema_snapshot_captured bit NOT NULL
        CONSTRAINT DF_encounter_services_result_schema_captured DEFAULT (0);
GO
IF NOT EXISTS (SELECT 1 FROM sys.check_constraints
               WHERE parent_object_id=OBJECT_ID(N'dbo.encounter_services')
                 AND name=N'CK_encounter_services_result_schema')
    ALTER TABLE dbo.encounter_services ADD CONSTRAINT CK_encounter_services_result_schema
        CHECK (result_schema_snapshot_json IS NULL OR ISJSON(result_schema_snapshot_json)=1);
GO
IF NOT EXISTS (SELECT 1 FROM sys.check_constraints
               WHERE parent_object_id=OBJECT_ID(N'dbo.encounter_services')
                 AND name=N'CK_encounter_services_result_schema_captured')
    ALTER TABLE dbo.encounter_services ADD CONSTRAINT CK_encounter_services_result_schema_captured
        CHECK ((result_schema_snapshot_captured=0 AND result_schema_snapshot_json IS NULL)
            OR result_schema_snapshot_captured=1);
GO
UPDATE es
   SET result_schema_snapshot_json=s.result_schema_json,
       result_schema_snapshot_captured=1
FROM dbo.encounter_services es
JOIN dbo.services s ON s.service_id=es.service_id
JOIN dbo.encounters e ON e.encounter_id=es.encounter_id
WHERE es.result_schema_snapshot_captured=0 AND es.status IN ('ORDERED','IN_PROGRESS')
  AND e.status IN ('WAITING','IN_PROGRESS');
GO

IF COL_LENGTH(N'dbo.encounter_services', N'public_id') IS NULL
    ALTER TABLE dbo.encounter_services ADD public_id uniqueidentifier NULL;
IF EXISTS (SELECT 1 FROM sys.columns WHERE object_id=OBJECT_ID(N'dbo.encounter_services') AND name=N'public_id' AND is_nullable=1)
BEGIN
    EXEC sys.sp_executesql N'UPDATE dbo.encounter_services SET public_id=NEWID() WHERE public_id IS NULL;';
    EXEC sys.sp_executesql N'ALTER TABLE dbo.encounter_services ALTER COLUMN public_id uniqueidentifier NOT NULL;';
END;
IF NOT EXISTS (SELECT 1 FROM sys.default_constraints WHERE parent_object_id=OBJECT_ID(N'dbo.encounter_services') AND name=N'DF_encounter_services_public_id')
    ALTER TABLE dbo.encounter_services ADD CONSTRAINT DF_encounter_services_public_id DEFAULT NEWSEQUENTIALID() FOR public_id;
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id=OBJECT_ID(N'dbo.encounter_services') AND name=N'UX_encounter_services_public_id')
    CREATE UNIQUE INDEX UX_encounter_services_public_id ON dbo.encounter_services(public_id);
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'dbo.encounter_services') AND name = N'IX_encounter_services_encounter')
    CREATE INDEX IX_encounter_services_encounter ON dbo.encounter_services(encounter_id, status)
    INCLUDE (service_id, quantity, unit_price_snapshot, discount_amount, line_amount);
GO

IF OBJECT_ID(N'dbo.service_results', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.service_results
    (
        service_result_id      bigint IDENTITY(1,1) NOT NULL,
        public_id               uniqueidentifier NOT NULL CONSTRAINT DF_service_results_public_id DEFAULT NEWSEQUENTIALID(),
        encounter_service_id   bigint NOT NULL,
        result_version         int NOT NULL CONSTRAINT DF_service_results_version DEFAULT (1),
        status                 varchar(20) NOT NULL CONSTRAINT DF_service_results_status DEFAULT ('DRAFT'),
        summary                nvarchar(max) NULL,
        conclusion             nvarchar(max) NULL,
        result_json            nvarchar(max) NULL,
        supersedes_result_id   bigint NULL,
        entered_by_user_id     bigint NOT NULL,
        entered_at_utc         datetime2(3) NOT NULL CONSTRAINT DF_service_results_entered DEFAULT SYSUTCDATETIME(),
        verified_by_user_id    bigint NULL,
        verified_at_utc        datetime2(3) NULL,
        row_ver                rowversion NOT NULL,
        CONSTRAINT PK_service_results PRIMARY KEY CLUSTERED (service_result_id),
        CONSTRAINT UX_service_results_public_id UNIQUE (public_id),
        CONSTRAINT FK_service_results_service FOREIGN KEY (encounter_service_id)
            REFERENCES dbo.encounter_services(encounter_service_id),
        CONSTRAINT FK_service_results_previous FOREIGN KEY (supersedes_result_id)
            REFERENCES dbo.service_results(service_result_id),
        CONSTRAINT FK_service_results_enterer FOREIGN KEY (entered_by_user_id) REFERENCES dbo.users(user_id),
        CONSTRAINT FK_service_results_verifier FOREIGN KEY (verified_by_user_id) REFERENCES dbo.users(user_id),
        CONSTRAINT UQ_service_results_version UNIQUE (encounter_service_id, result_version),
        CONSTRAINT CK_service_results_version CHECK (result_version > 0),
        CONSTRAINT CK_service_results_status CHECK (status IN ('DRAFT','PRELIMINARY','FINAL','AMENDED','CANCELLED')),
        CONSTRAINT CK_service_results_json CHECK (result_json IS NULL OR ISJSON(result_json) = 1),
        CONSTRAINT CK_service_results_verified CHECK
            ((status IN ('FINAL','AMENDED') AND verified_by_user_id IS NOT NULL AND verified_at_utc IS NOT NULL)
             OR status NOT IN ('FINAL','AMENDED')),
        CONSTRAINT CK_service_results_supersession CHECK
            ((result_version = 1 AND supersedes_result_id IS NULL)
             OR (result_version > 1 AND supersedes_result_id IS NOT NULL))
    );
END;
GO

IF COL_LENGTH(N'dbo.service_results', N'public_id') IS NULL
    ALTER TABLE dbo.service_results ADD public_id uniqueidentifier NULL;
IF EXISTS (SELECT 1 FROM sys.columns WHERE object_id=OBJECT_ID(N'dbo.service_results') AND name=N'public_id' AND is_nullable=1)
BEGIN
    EXEC sys.sp_executesql N'UPDATE dbo.service_results SET public_id=NEWID() WHERE public_id IS NULL;';
    EXEC sys.sp_executesql N'ALTER TABLE dbo.service_results ALTER COLUMN public_id uniqueidentifier NOT NULL;';
END;
IF NOT EXISTS (SELECT 1 FROM sys.default_constraints WHERE parent_object_id=OBJECT_ID(N'dbo.service_results') AND name=N'DF_service_results_public_id')
    ALTER TABLE dbo.service_results ADD CONSTRAINT DF_service_results_public_id DEFAULT NEWSEQUENTIALID() FOR public_id;
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id=OBJECT_ID(N'dbo.service_results') AND name=N'UX_service_results_public_id')
    CREATE UNIQUE INDEX UX_service_results_public_id ON dbo.service_results(public_id);
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'dbo.service_results') AND name = N'UX_service_results_supersedes')
    CREATE UNIQUE INDEX UX_service_results_supersedes ON dbo.service_results(supersedes_result_id)
    WHERE supersedes_result_id IS NOT NULL;
GO

IF OBJECT_ID(N'dbo.service_result_values', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.service_result_values
    (
        service_result_value_id bigint IDENTITY(1,1) NOT NULL,
        service_result_id       bigint NOT NULL,
        item_code               varchar(50) NOT NULL,
        item_name               nvarchar(200) NOT NULL,
        value_text              nvarchar(1000) NULL,
        value_numeric           decimal(20,6) NULL,
        unit                    nvarchar(50) NULL,
        reference_range        nvarchar(200) NULL,
        abnormal_flag          varchar(10) NULL,
        display_order          int NOT NULL CONSTRAINT DF_result_values_order DEFAULT (0),
        CONSTRAINT PK_service_result_values PRIMARY KEY CLUSTERED (service_result_value_id),
        CONSTRAINT FK_result_values_result FOREIGN KEY (service_result_id) REFERENCES dbo.service_results(service_result_id),
        CONSTRAINT UQ_result_values_item UNIQUE (service_result_id, item_code),
        CONSTRAINT CK_result_values_value CHECK (value_text IS NOT NULL OR value_numeric IS NOT NULL),
        CONSTRAINT CK_result_values_flag CHECK
            (abnormal_flag IS NULL OR abnormal_flag IN ('L','H','LL','HH','A','N'))
    );
END;
GO

IF OBJECT_ID(N'dbo.medical_attachments', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.medical_attachments
    (
        medical_attachment_id bigint IDENTITY(1,1) NOT NULL,
        encounter_id          bigint NOT NULL,
        encounter_service_id  bigint NULL,
        file_name              nvarchar(255) NOT NULL,
        storage_key           nvarchar(500) NOT NULL,
        mime_type             varchar(100) NOT NULL,
        byte_size             bigint NOT NULL,
        sha256_hash           binary(32) NOT NULL,
        category              varchar(30) NOT NULL,
        description           nvarchar(500) NULL,
        uploaded_by_user_id   bigint NOT NULL,
        uploaded_at_utc       datetime2(3) NOT NULL CONSTRAINT DF_attachments_uploaded DEFAULT SYSUTCDATETIME(),
        CONSTRAINT PK_medical_attachments PRIMARY KEY CLUSTERED (medical_attachment_id),
        CONSTRAINT FK_attachments_encounter FOREIGN KEY (encounter_id) REFERENCES dbo.encounters(encounter_id),
        CONSTRAINT FK_attachments_service FOREIGN KEY (encounter_service_id)
            REFERENCES dbo.encounter_services(encounter_service_id),
        CONSTRAINT FK_attachments_user FOREIGN KEY (uploaded_by_user_id) REFERENCES dbo.users(user_id),
        CONSTRAINT UQ_attachments_storage UNIQUE (storage_key),
        CONSTRAINT CK_attachments_size CHECK (byte_size > 0),
        CONSTRAINT CK_attachments_category CHECK
            (category IN ('LAB','IMAGING','PRESCRIPTION','CONSENT','REFERRAL','OTHER'))
    );
END;
GO

IF OBJECT_ID(N'dbo.encounter_signatures', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.encounter_signatures
    (
        encounter_signature_id bigint IDENTITY(1,1) NOT NULL,
        encounter_id           bigint NOT NULL,
        canonical_schema_version varchar(30) NOT NULL,
        payload_sha256         binary(32) NOT NULL,
        signature_type         varchar(30) NOT NULL,
        signature_algorithm    varchar(50) NULL,
        signature_value        varbinary(max) NULL,
        certificate_thumbprint varchar(128) NULL,
        signed_by_user_id      bigint NOT NULL,
        signed_at_utc          datetime2(3) NOT NULL CONSTRAINT DF_encounter_signatures_signed DEFAULT SYSUTCDATETIME(),
        CONSTRAINT PK_encounter_signatures PRIMARY KEY CLUSTERED (encounter_signature_id),
        CONSTRAINT FK_encounter_signatures_encounter FOREIGN KEY (encounter_id) REFERENCES dbo.encounters(encounter_id),
        CONSTRAINT FK_encounter_signatures_user FOREIGN KEY (signed_by_user_id) REFERENCES dbo.users(user_id),
        CONSTRAINT UQ_encounter_signatures_encounter UNIQUE (encounter_id),
        CONSTRAINT CK_encounter_signatures_type CHECK
            (signature_type IN ('HASH_ATTESTATION','DIGITAL_SIGNATURE')),
        CONSTRAINT CK_encounter_signatures_material CHECK
            ((signature_type = 'HASH_ATTESTATION' AND signature_value IS NULL)
             OR (signature_type = 'DIGITAL_SIGNATURE' AND signature_value IS NOT NULL
                 AND signature_algorithm IS NOT NULL AND certificate_thumbprint IS NOT NULL))
    );
END;
GO

IF OBJECT_ID(N'dbo.clinical_record_releases', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.clinical_record_releases
    (
        encounter_id        bigint NOT NULL,
        released_by_user_id bigint NOT NULL,
        released_at_utc     datetime2(3) NOT NULL CONSTRAINT DF_clinical_record_releases_at DEFAULT SYSUTCDATETIME(),
        CONSTRAINT PK_clinical_record_releases PRIMARY KEY CLUSTERED (encounter_id),
        CONSTRAINT FK_clinical_record_releases_encounter FOREIGN KEY (encounter_id) REFERENCES dbo.encounters(encounter_id),
        CONSTRAINT FK_clinical_record_releases_user FOREIGN KEY (released_by_user_id) REFERENCES dbo.users(user_id)
    );
END;
GO

IF OBJECT_ID(N'dbo.encounter_amendments', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.encounter_amendments
    (
        encounter_amendment_id bigint IDENTITY(1,1) NOT NULL,
        public_id               uniqueidentifier NOT NULL CONSTRAINT DF_encounter_amendments_public_id DEFAULT NEWSEQUENTIALID(),
        encounter_id           bigint NOT NULL,
        amendment_no           int NOT NULL,
        reason                 nvarchar(1000) NOT NULL,
        amendment_content      nvarchar(max) NOT NULL,
        previous_chain_hash    binary(32) NOT NULL,
        amendment_hash         binary(32) NOT NULL,
        signature_algorithm    varchar(50) NULL,
        signature_value        varbinary(max) NULL,
        amended_by_user_id     bigint NOT NULL,
        amended_at_utc         datetime2(3) NOT NULL CONSTRAINT DF_amendments_created DEFAULT SYSUTCDATETIME(),
        CONSTRAINT PK_encounter_amendments PRIMARY KEY CLUSTERED (encounter_amendment_id),
        CONSTRAINT UX_encounter_amendments_public_id UNIQUE (public_id),
        CONSTRAINT FK_amendments_encounter FOREIGN KEY (encounter_id) REFERENCES dbo.encounters(encounter_id),
        CONSTRAINT FK_amendments_user FOREIGN KEY (amended_by_user_id) REFERENCES dbo.users(user_id),
        CONSTRAINT UQ_amendments_number UNIQUE (encounter_id, amendment_no),
        CONSTRAINT CK_amendments_number CHECK (amendment_no > 0)
    );
END;
GO

IF COL_LENGTH(N'dbo.encounter_amendments', N'public_id') IS NULL
    ALTER TABLE dbo.encounter_amendments ADD public_id uniqueidentifier NULL;
IF EXISTS (SELECT 1 FROM sys.columns WHERE object_id=OBJECT_ID(N'dbo.encounter_amendments') AND name=N'public_id' AND is_nullable=1)
BEGIN
    EXEC sys.sp_executesql N'UPDATE dbo.encounter_amendments SET public_id=NEWID() WHERE public_id IS NULL;';
    EXEC sys.sp_executesql N'ALTER TABLE dbo.encounter_amendments ALTER COLUMN public_id uniqueidentifier NOT NULL;';
END;
IF NOT EXISTS (SELECT 1 FROM sys.default_constraints WHERE parent_object_id=OBJECT_ID(N'dbo.encounter_amendments') AND name=N'DF_encounter_amendments_public_id')
    ALTER TABLE dbo.encounter_amendments ADD CONSTRAINT DF_encounter_amendments_public_id DEFAULT NEWSEQUENTIALID() FOR public_id;
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id=OBJECT_ID(N'dbo.encounter_amendments') AND name=N'UX_encounter_amendments_public_id')
    CREATE UNIQUE INDEX UX_encounter_amendments_public_id ON dbo.encounter_amendments(public_id);
GO

/*=============================================================================
  7. THUỐC, LÔ, TỒN KHO, ĐƠN THUỐC VÀ CẤP PHÁT
=============================================================================*/

IF OBJECT_ID(N'dbo.suppliers', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.suppliers
    (
        supplier_id       bigint IDENTITY(1,1) NOT NULL,
        supplier_code     varchar(30) NOT NULL,
        supplier_name     nvarchar(200) NOT NULL,
        tax_code          varchar(30) NULL,
        phone             varchar(20) NULL,
        email             varchar(254) NULL,
        address_line      nvarchar(300) NULL,
        is_active         bit NOT NULL CONSTRAINT DF_suppliers_active DEFAULT (1),
        CONSTRAINT PK_suppliers PRIMARY KEY CLUSTERED (supplier_id),
        CONSTRAINT UQ_suppliers_code UNIQUE (supplier_code)
    );
END;
GO

IF OBJECT_ID(N'dbo.inventory_locations', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.inventory_locations
    (
        inventory_location_id bigint IDENTITY(1,1) NOT NULL,
        branch_id             bigint NOT NULL,
        location_code         varchar(30) NOT NULL,
        location_name         nvarchar(150) NOT NULL,
        location_type         varchar(20) NOT NULL,
        is_dispensing         bit NOT NULL CONSTRAINT DF_locations_dispensing DEFAULT (0),
        is_active             bit NOT NULL CONSTRAINT DF_locations_active DEFAULT (1),
        CONSTRAINT PK_inventory_locations PRIMARY KEY CLUSTERED (inventory_location_id),
        CONSTRAINT FK_locations_branch FOREIGN KEY (branch_id) REFERENCES dbo.branches(branch_id),
        CONSTRAINT UQ_locations_branch_code UNIQUE (branch_id, location_code),
        CONSTRAINT CK_locations_type CHECK (location_type IN ('WAREHOUSE','PHARMACY','CABINET','QUARANTINE'))
    );
END;
GO

IF OBJECT_ID(N'dbo.medicines', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.medicines
    (
        medicine_id        bigint IDENTITY(1,1) NOT NULL,
        medicine_code      varchar(30) NOT NULL,
        generic_name       nvarchar(250) NOT NULL,
        brand_name         nvarchar(250) NULL,
        active_ingredient  nvarchar(500) NOT NULL,
        strength           nvarchar(100) NOT NULL,
        dosage_form        nvarchar(100) NOT NULL,
        route              nvarchar(100) NOT NULL,
        base_unit          nvarchar(30) NOT NULL,
        registration_no   nvarchar(100) NULL,
        manufacturer      nvarchar(200) NULL,
        requires_prescription bit NOT NULL CONSTRAINT DF_medicines_rx DEFAULT (1),
        controlled_level  varchar(20) NOT NULL CONSTRAINT DF_medicines_controlled DEFAULT ('NONE'),
        reorder_level     decimal(18,3) NOT NULL CONSTRAINT DF_medicines_reorder DEFAULT (0),
        current_sale_price decimal(19,2) NOT NULL CONSTRAINT DF_medicines_price DEFAULT (0),
        is_active         bit NOT NULL CONSTRAINT DF_medicines_active DEFAULT (1),
        created_at_utc    datetime2(3) NOT NULL CONSTRAINT DF_medicines_created DEFAULT SYSUTCDATETIME(),
        updated_at_utc    datetime2(3) NOT NULL CONSTRAINT DF_medicines_updated DEFAULT SYSUTCDATETIME(),
        row_ver           rowversion NOT NULL,
        CONSTRAINT PK_medicines PRIMARY KEY CLUSTERED (medicine_id),
        CONSTRAINT UQ_medicines_code UNIQUE (medicine_code),
        CONSTRAINT CK_medicines_controlled CHECK (controlled_level IN ('NONE','PSYCHOTROPIC','NARCOTIC','OTHER')),
        CONSTRAINT CK_medicines_reorder CHECK (reorder_level >= 0),
        CONSTRAINT CK_medicines_price CHECK (current_sale_price >= 0)
    );
END;
GO

IF OBJECT_ID(N'dbo.medicine_allergens', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.medicine_allergens
    (
        medicine_id       bigint NOT NULL,
        allergen_id       bigint NOT NULL,
        is_active         bit NOT NULL CONSTRAINT DF_medicine_allergens_active DEFAULT (1),
        created_by_user_id bigint NULL,
        created_at_utc    datetime2(3) NOT NULL CONSTRAINT DF_medicine_allergens_created DEFAULT SYSUTCDATETIME(),
        CONSTRAINT PK_medicine_allergens PRIMARY KEY CLUSTERED (medicine_id,allergen_id),
        CONSTRAINT FK_medicine_allergens_medicine FOREIGN KEY (medicine_id) REFERENCES dbo.medicines(medicine_id),
        CONSTRAINT FK_medicine_allergens_allergen FOREIGN KEY (allergen_id) REFERENCES dbo.allergens(allergen_id),
        CONSTRAINT FK_medicine_allergens_creator FOREIGN KEY (created_by_user_id) REFERENCES dbo.users(user_id)
    );
END;
GO

-- Baseline cũ chỉ có chuỗi hoạt chất. Giữ tương thích bằng một mapping chính xác;
-- thuốc phối hợp mới phải truyền danh sách dị nguyên tách riêng qua public command.
INSERT dbo.allergens(canonical_name,allergen_type)
SELECT source.canonical_name,'DRUG'
FROM
(
    SELECT TRIM(active_ingredient) AS canonical_name,
           ROW_NUMBER() OVER (PARTITION BY TRIM(active_ingredient) ORDER BY medicine_id) AS rn
    FROM dbo.medicines
    WHERE LEN(TRIM(active_ingredient)) BETWEEN 2 AND 200
) source
WHERE source.rn=1
  AND NOT EXISTS (SELECT 1 FROM dbo.allergens a
                  WHERE a.allergen_type='DRUG' AND a.canonical_name=source.canonical_name);
INSERT dbo.medicine_allergens(medicine_id,allergen_id)
SELECT m.medicine_id,a.allergen_id
FROM dbo.medicines m
JOIN dbo.allergens a ON a.allergen_type='DRUG' AND a.canonical_name=TRIM(m.active_ingredient)
WHERE NOT EXISTS (SELECT 1 FROM dbo.medicine_allergens ma WHERE ma.medicine_id=m.medicine_id);
GO

IF OBJECT_ID(N'dbo.medicine_batches', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.medicine_batches
    (
        medicine_batch_id bigint IDENTITY(1,1) NOT NULL,
        medicine_id       bigint NOT NULL,
        supplier_id       bigint NULL,
        batch_number      nvarchar(80) NOT NULL,
        manufactured_date date NULL,
        expiry_date       date NOT NULL,
        purchase_price    decimal(19,2) NOT NULL,
        sale_price        decimal(19,2) NOT NULL,
        status            varchar(20) NOT NULL CONSTRAINT DF_batches_status DEFAULT ('AVAILABLE'),
        received_at_utc   datetime2(3) NOT NULL CONSTRAINT DF_batches_received DEFAULT SYSUTCDATETIME(),
        created_at_utc    datetime2(3) NOT NULL CONSTRAINT DF_batches_created DEFAULT SYSUTCDATETIME(),
        row_ver           rowversion NOT NULL,
        CONSTRAINT PK_medicine_batches PRIMARY KEY CLUSTERED (medicine_batch_id),
        CONSTRAINT FK_batches_medicine FOREIGN KEY (medicine_id) REFERENCES dbo.medicines(medicine_id),
        CONSTRAINT FK_batches_supplier FOREIGN KEY (supplier_id) REFERENCES dbo.suppliers(supplier_id),
        CONSTRAINT UQ_batches_medicine_number UNIQUE (medicine_id, batch_number),
        CONSTRAINT CK_batches_dates CHECK (manufactured_date IS NULL OR expiry_date > manufactured_date),
        CONSTRAINT CK_batches_prices CHECK (purchase_price >= 0 AND sale_price >= 0),
        CONSTRAINT CK_batches_status CHECK (status IN ('AVAILABLE','QUARANTINED','RECALLED','EXPIRED','DEPLETED'))
    );
END;
GO

IF COL_LENGTH(N'dbo.medicine_batches',N'origin_branch_id') IS NULL
    ALTER TABLE dbo.medicine_batches ADD origin_branch_id bigint NULL;
IF NOT EXISTS (SELECT 1 FROM sys.foreign_keys WHERE parent_object_id=OBJECT_ID(N'dbo.medicine_batches')
    AND name=N'FK_medicine_batches_origin_branch')
    ALTER TABLE dbo.medicine_batches ADD CONSTRAINT FK_medicine_batches_origin_branch
    FOREIGN KEY(origin_branch_id) REFERENCES dbo.branches(branch_id);
GO

IF OBJECT_ID(N'dbo.inventory_balances', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.inventory_balances
    (
        inventory_location_id bigint NOT NULL,
        medicine_batch_id     bigint NOT NULL,
        quantity_on_hand      decimal(18,3) NOT NULL CONSTRAINT DF_balances_on_hand DEFAULT (0),
        quantity_reserved     decimal(18,3) NOT NULL CONSTRAINT DF_balances_reserved DEFAULT (0),
        available_quantity    AS CONVERT(decimal(18,3), quantity_on_hand - quantity_reserved) PERSISTED,
        last_movement_at_utc  datetime2(3) NULL,
        row_ver               rowversion NOT NULL,
        CONSTRAINT PK_inventory_balances PRIMARY KEY CLUSTERED (inventory_location_id, medicine_batch_id),
        CONSTRAINT FK_balances_location FOREIGN KEY (inventory_location_id)
            REFERENCES dbo.inventory_locations(inventory_location_id),
        CONSTRAINT FK_balances_batch FOREIGN KEY (medicine_batch_id) REFERENCES dbo.medicine_batches(medicine_batch_id),
        CONSTRAINT CK_balances_quantities CHECK
            (quantity_on_hand >= 0 AND quantity_reserved >= 0 AND quantity_reserved <= quantity_on_hand)
    );
END;
GO

IF OBJECT_ID(N'dbo.prescriptions', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.prescriptions
    (
        prescription_id      bigint IDENTITY(1,1) NOT NULL,
        prescription_code    varchar(40) NOT NULL,
        encounter_id         bigint NOT NULL,
        patient_id           bigint NOT NULL,
        doctor_id            bigint NOT NULL,
        branch_id            bigint NOT NULL,
        status               varchar(30) NOT NULL CONSTRAINT DF_prescriptions_status DEFAULT ('DRAFT'),
        issued_at_utc        datetime2(3) NULL,
        valid_until          date NULL,
        clinical_notes       nvarchar(1000) NULL,
        general_instructions nvarchar(1000) NULL,
        cancelled_at_utc     datetime2(3) NULL,
        cancelled_by_user_id bigint NULL,
        cancellation_reason  nvarchar(500) NULL,
        created_by_user_id   bigint NOT NULL,
        created_at_utc       datetime2(3) NOT NULL CONSTRAINT DF_prescriptions_created DEFAULT SYSUTCDATETIME(),
        updated_at_utc       datetime2(3) NOT NULL CONSTRAINT DF_prescriptions_updated DEFAULT SYSUTCDATETIME(),
        row_ver              rowversion NOT NULL,
        CONSTRAINT PK_prescriptions PRIMARY KEY CLUSTERED (prescription_id),
        CONSTRAINT FK_prescriptions_encounter FOREIGN KEY (encounter_id) REFERENCES dbo.encounters(encounter_id),
        CONSTRAINT FK_prescriptions_patient FOREIGN KEY (patient_id) REFERENCES dbo.patients(patient_id),
        CONSTRAINT FK_prescriptions_doctor FOREIGN KEY (doctor_id) REFERENCES dbo.doctors(doctor_id),
        CONSTRAINT FK_prescriptions_branch FOREIGN KEY (branch_id) REFERENCES dbo.branches(branch_id),
        CONSTRAINT FK_prescriptions_canceller FOREIGN KEY (cancelled_by_user_id) REFERENCES dbo.users(user_id),
        CONSTRAINT FK_prescriptions_creator FOREIGN KEY (created_by_user_id) REFERENCES dbo.users(user_id),
        CONSTRAINT UQ_prescriptions_code UNIQUE (prescription_code),
        CONSTRAINT CK_prescriptions_status CHECK (status IN
            ('DRAFT','ISSUED','PARTIALLY_DISPENSED','DISPENSED','CANCELLED','EXPIRED')),
        CONSTRAINT CK_prescriptions_issued CHECK
            ((status IN ('ISSUED','PARTIALLY_DISPENSED','DISPENSED')
              AND issued_at_utc IS NOT NULL AND valid_until IS NOT NULL)
             OR status NOT IN ('ISSUED','PARTIALLY_DISPENSED','DISPENSED')),
        CONSTRAINT CK_prescriptions_cancelled CHECK
            ((status = 'CANCELLED' AND cancelled_at_utc IS NOT NULL
              AND cancelled_by_user_id IS NOT NULL AND cancellation_reason IS NOT NULL)
             OR status <> 'CANCELLED')
    );
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'dbo.prescriptions') AND name = N'IX_prescriptions_encounter')
    CREATE INDEX IX_prescriptions_encounter ON dbo.prescriptions(encounter_id, status);
GO

IF OBJECT_ID(N'dbo.prescription_items', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.prescription_items
    (
        prescription_item_id bigint IDENTITY(1,1) NOT NULL,
        prescription_id      bigint NOT NULL,
        medicine_id          bigint NOT NULL,
        medicine_name_snapshot nvarchar(300) NOT NULL,
        strength_snapshot    nvarchar(100) NOT NULL,
        dosage_form_snapshot nvarchar(100) NOT NULL,
        route_snapshot       nvarchar(100) NOT NULL,
        prescribed_quantity decimal(18,3) NOT NULL,
        dispensed_quantity  decimal(18,3) NOT NULL CONSTRAINT DF_prescription_items_dispensed DEFAULT (0),
        dose                 nvarchar(100) NOT NULL,
        frequency            nvarchar(100) NOT NULL,
        duration_days        smallint NULL,
        timing_instruction   nvarchar(200) NULL,
        usage_instruction    nvarchar(1000) NOT NULL,
        sort_order           smallint NOT NULL CONSTRAINT DF_prescription_items_order DEFAULT (0),
        row_ver              rowversion NOT NULL,
        CONSTRAINT PK_prescription_items PRIMARY KEY CLUSTERED (prescription_item_id),
        CONSTRAINT FK_prescription_items_prescription FOREIGN KEY (prescription_id)
            REFERENCES dbo.prescriptions(prescription_id),
        CONSTRAINT FK_prescription_items_medicine FOREIGN KEY (medicine_id) REFERENCES dbo.medicines(medicine_id),
        CONSTRAINT CK_prescription_items_quantity CHECK
            (prescribed_quantity > 0 AND dispensed_quantity >= 0 AND dispensed_quantity <= prescribed_quantity),
        CONSTRAINT CK_prescription_items_duration CHECK (duration_days IS NULL OR duration_days > 0)
    );
END;
GO

IF COL_LENGTH(N'dbo.prescription_items',N'allergy_override_reason') IS NULL
    ALTER TABLE dbo.prescription_items ADD allergy_override_reason nvarchar(500) NULL;
IF COL_LENGTH(N'dbo.prescription_items',N'allergy_override_by_user_id') IS NULL
    ALTER TABLE dbo.prescription_items ADD allergy_override_by_user_id bigint NULL;
IF NOT EXISTS (SELECT 1 FROM sys.foreign_keys WHERE parent_object_id=OBJECT_ID(N'dbo.prescription_items')
    AND name=N'FK_prescription_items_allergy_override_user')
    ALTER TABLE dbo.prescription_items ADD CONSTRAINT FK_prescription_items_allergy_override_user
    FOREIGN KEY(allergy_override_by_user_id) REFERENCES dbo.users(user_id);
GO

IF OBJECT_ID(N'dbo.dispensations', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.dispensations
    (
        dispensation_id       bigint IDENTITY(1,1) NOT NULL,
        dispensation_code     varchar(40) NOT NULL,
        prescription_id       bigint NOT NULL,
        branch_id             bigint NOT NULL,
        inventory_location_id bigint NOT NULL,
        status                varchar(20) NOT NULL CONSTRAINT DF_dispensations_status DEFAULT ('DRAFT'),
        dispensed_by_user_id  bigint NOT NULL,
        opened_at_utc         datetime2(3) NOT NULL CONSTRAINT DF_dispensations_opened DEFAULT SYSUTCDATETIME(),
        completed_at_utc      datetime2(3) NULL,
        cancelled_at_utc      datetime2(3) NULL,
        notes                 nvarchar(1000) NULL,
        row_ver               rowversion NOT NULL,
        CONSTRAINT PK_dispensations PRIMARY KEY CLUSTERED (dispensation_id),
        CONSTRAINT FK_dispensations_prescription FOREIGN KEY (prescription_id) REFERENCES dbo.prescriptions(prescription_id),
        CONSTRAINT FK_dispensations_branch FOREIGN KEY (branch_id) REFERENCES dbo.branches(branch_id),
        CONSTRAINT FK_dispensations_location FOREIGN KEY (inventory_location_id)
            REFERENCES dbo.inventory_locations(inventory_location_id),
        CONSTRAINT FK_dispensations_user FOREIGN KEY (dispensed_by_user_id) REFERENCES dbo.users(user_id),
        CONSTRAINT UQ_dispensations_code UNIQUE (dispensation_code),
        CONSTRAINT CK_dispensations_status CHECK (status IN ('DRAFT','COMPLETED','CANCELLED')),
        CONSTRAINT CK_dispensations_completed CHECK
            ((status = 'COMPLETED' AND completed_at_utc IS NOT NULL) OR status <> 'COMPLETED'),
        CONSTRAINT CK_dispensations_cancelled CHECK
            ((status = 'CANCELLED' AND cancelled_at_utc IS NOT NULL) OR status <> 'CANCELLED')
    );
END;
GO


IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'dbo.dispensations') AND name = N'UX_dispensations_open_prescription')
    CREATE UNIQUE INDEX UX_dispensations_open_prescription
    ON dbo.dispensations(prescription_id) WHERE status = 'DRAFT';
GO

IF OBJECT_ID(N'dbo.dispensation_items', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.dispensation_items
    (
        dispensation_item_id  bigint IDENTITY(1,1) NOT NULL,
        dispensation_id       bigint NOT NULL,
        prescription_item_id  bigint NOT NULL,
        medicine_batch_id     bigint NOT NULL,
        quantity              decimal(18,3) NOT NULL,
        unit_price_snapshot   decimal(19,2) NOT NULL,
        line_amount           AS CONVERT(decimal(19,2), ROUND(quantity * unit_price_snapshot, 2)) PERSISTED,
        dispensed_at_utc      datetime2(3) NOT NULL CONSTRAINT DF_dispensation_items_time DEFAULT SYSUTCDATETIME(),
        CONSTRAINT PK_dispensation_items PRIMARY KEY CLUSTERED (dispensation_item_id),
        CONSTRAINT FK_dispensation_items_dispensation FOREIGN KEY (dispensation_id)
            REFERENCES dbo.dispensations(dispensation_id),
        CONSTRAINT FK_dispensation_items_rx_item FOREIGN KEY (prescription_item_id)
            REFERENCES dbo.prescription_items(prescription_item_id),
        CONSTRAINT FK_dispensation_items_batch FOREIGN KEY (medicine_batch_id)
            REFERENCES dbo.medicine_batches(medicine_batch_id),
        CONSTRAINT CK_dispensation_items_quantity CHECK (quantity > 0),
        CONSTRAINT CK_dispensation_items_price CHECK (unit_price_snapshot >= 0)
    );
END;
GO

IF COL_LENGTH(N'dbo.dispensation_items',N'allergy_override_reason') IS NULL
    ALTER TABLE dbo.dispensation_items ADD allergy_override_reason nvarchar(500) NULL;
IF COL_LENGTH(N'dbo.dispensation_items',N'allergy_override_by_user_id') IS NULL
    ALTER TABLE dbo.dispensation_items ADD allergy_override_by_user_id bigint NULL;
IF NOT EXISTS (SELECT 1 FROM sys.foreign_keys WHERE parent_object_id=OBJECT_ID(N'dbo.dispensation_items')
    AND name=N'FK_dispensation_items_allergy_override_user')
    ALTER TABLE dbo.dispensation_items ADD CONSTRAINT FK_dispensation_items_allergy_override_user
    FOREIGN KEY(allergy_override_by_user_id) REFERENCES dbo.users(user_id);
GO

IF OBJECT_ID(N'dbo.inventory_movements', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.inventory_movements
    (
        inventory_movement_id bigint IDENTITY(1,1) NOT NULL,
        inventory_location_id bigint NOT NULL,
        medicine_batch_id     bigint NOT NULL,
        movement_type         varchar(30) NOT NULL,
        quantity_delta        decimal(18,3) NOT NULL,
        balance_after         decimal(18,3) NOT NULL,
        unit_cost             decimal(19,2) NULL,
        reference_type        varchar(30) NULL,
        reference_id          bigint NULL,
        dispensation_item_id  bigint NULL,
        reverses_movement_id  bigint NULL,
        reason                nvarchar(500) NULL,
        performed_by_user_id  bigint NOT NULL,
        occurred_at_utc       datetime2(3) NOT NULL CONSTRAINT DF_inventory_movements_time DEFAULT SYSUTCDATETIME(),
        request_id            uniqueidentifier NULL,
        CONSTRAINT PK_inventory_movements PRIMARY KEY CLUSTERED (inventory_movement_id),
        CONSTRAINT FK_inventory_movements_location FOREIGN KEY (inventory_location_id)
            REFERENCES dbo.inventory_locations(inventory_location_id),
        CONSTRAINT FK_inventory_movements_batch FOREIGN KEY (medicine_batch_id)
            REFERENCES dbo.medicine_batches(medicine_batch_id),
        CONSTRAINT FK_inventory_movements_item FOREIGN KEY (dispensation_item_id)
            REFERENCES dbo.dispensation_items(dispensation_item_id),
        CONSTRAINT FK_inventory_movements_reversed FOREIGN KEY (reverses_movement_id)
            REFERENCES dbo.inventory_movements(inventory_movement_id),
        CONSTRAINT FK_inventory_movements_user FOREIGN KEY (performed_by_user_id) REFERENCES dbo.users(user_id),
        CONSTRAINT CK_inventory_movements_type CHECK (movement_type IN
            ('RECEIPT','DISPENSE','RETURN_TO_STOCK','TRANSFER_IN','TRANSFER_OUT','ADJUST_IN','ADJUST_OUT','EXPIRE_OUT','REVERSAL')),
        CONSTRAINT CK_inventory_movements_delta CHECK (quantity_delta <> 0),
        CONSTRAINT CK_inventory_movements_balance CHECK (balance_after >= 0),
        CONSTRAINT CK_inventory_movements_reversal CHECK
            ((movement_type = 'REVERSAL' AND reverses_movement_id IS NOT NULL)
             OR (movement_type <> 'REVERSAL' AND reverses_movement_id IS NULL))
    );
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'dbo.inventory_movements') AND name = N'UX_inventory_movements_reversal')
    CREATE UNIQUE INDEX UX_inventory_movements_reversal ON dbo.inventory_movements(reverses_movement_id)
    WHERE reverses_movement_id IS NOT NULL;
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'dbo.inventory_movements') AND name = N'IX_inventory_movements_ledger')
    CREATE INDEX IX_inventory_movements_ledger
    ON dbo.inventory_movements(inventory_location_id, medicine_batch_id, occurred_at_utc, inventory_movement_id);
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'dbo.inventory_movements') AND name = N'UX_inventory_movements_dispense_item')
    CREATE UNIQUE INDEX UX_inventory_movements_dispense_item
    ON dbo.inventory_movements(dispensation_item_id)
    WHERE dispensation_item_id IS NOT NULL AND movement_type = 'DISPENSE';
GO

IF OBJECT_ID(N'dbo.dispensation_item_reversals', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.dispensation_item_reversals
    (
        dispensation_item_reversal_id bigint IDENTITY(1,1) NOT NULL,
        dispensation_item_id          bigint NOT NULL,
        reversal_movement_id          bigint NOT NULL,
        return_location_id            bigint NOT NULL,
        disposition                   varchar(20) NOT NULL,
        reason                        nvarchar(500) NOT NULL,
        reversed_by_user_id           bigint NOT NULL,
        reversed_at_utc               datetime2(3) NOT NULL CONSTRAINT DF_dispense_reversals_time DEFAULT SYSUTCDATETIME(),
        CONSTRAINT PK_dispensation_item_reversals PRIMARY KEY CLUSTERED (dispensation_item_reversal_id),
        CONSTRAINT FK_dispense_reversals_item FOREIGN KEY (dispensation_item_id)
            REFERENCES dbo.dispensation_items(dispensation_item_id),
        CONSTRAINT FK_dispense_reversals_movement FOREIGN KEY (reversal_movement_id)
            REFERENCES dbo.inventory_movements(inventory_movement_id),
        CONSTRAINT FK_dispense_reversals_location FOREIGN KEY (return_location_id)
            REFERENCES dbo.inventory_locations(inventory_location_id),
        CONSTRAINT FK_dispense_reversals_user FOREIGN KEY (reversed_by_user_id) REFERENCES dbo.users(user_id),
        CONSTRAINT UQ_dispense_reversals_item UNIQUE (dispensation_item_id),
        CONSTRAINT UQ_dispense_reversals_movement UNIQUE (reversal_movement_id),
        CONSTRAINT CK_dispense_reversals_disposition CHECK (disposition IN ('SELLABLE','QUARANTINE','DESTROY'))
    );
END;
GO

IF COL_LENGTH(N'dbo.dispensation_item_reversals',N'sellable_inspection_confirmed') IS NULL
    ALTER TABLE dbo.dispensation_item_reversals ADD sellable_inspection_confirmed bit NOT NULL
        CONSTRAINT DF_dispense_reversals_sellable_inspection DEFAULT (0);
GO
/* Historical SELLABLE reversals predate inspection evidence; enforce the rule for new writes. */
IF NOT EXISTS (SELECT 1 FROM sys.check_constraints
               WHERE parent_object_id=OBJECT_ID(N'dbo.dispensation_item_reversals')
                 AND name=N'CK_dispense_reversals_sellable_inspection')
    ALTER TABLE dbo.dispensation_item_reversals WITH NOCHECK
        ADD CONSTRAINT CK_dispense_reversals_sellable_inspection
        CHECK ((disposition='SELLABLE' AND sellable_inspection_confirmed=1)
            OR (disposition<>'SELLABLE' AND sellable_inspection_confirmed=0));
GO

/* Slice 12: stable identifiers for every pharmacy resource exposed by the API. */
DECLARE @pharmacy_table sysname,@pharmacy_sql nvarchar(max);
DECLARE pharmacy_public_ids CURSOR LOCAL FAST_FORWARD FOR
    SELECT table_name FROM (VALUES
        (N'suppliers'),(N'inventory_locations'),(N'medicines'),(N'medicine_batches'),
        (N'prescriptions'),(N'prescription_items'),(N'dispensations'),
        (N'dispensation_items'),(N'inventory_movements')
    ) AS resources(table_name);
OPEN pharmacy_public_ids;
FETCH NEXT FROM pharmacy_public_ids INTO @pharmacy_table;
WHILE @@FETCH_STATUS=0
BEGIN
    IF COL_LENGTH(N'dbo.'+@pharmacy_table,N'public_id') IS NULL
    BEGIN
        SET @pharmacy_sql=N'ALTER TABLE dbo.'+QUOTENAME(@pharmacy_table)
            +N' ADD public_id uniqueidentifier NULL;';
        EXEC sys.sp_executesql @pharmacy_sql;
    END;
    IF @pharmacy_table IN (N'inventory_movements',N'dispensation_items')
       AND OBJECT_ID(N'dbo.'+CASE WHEN @pharmacy_table=N'inventory_movements'
           THEN N'trg_inventory_movements_append_only' ELSE N'trg_dispensation_items_append_only' END,N'TR') IS NOT NULL
    BEGIN
        SET @pharmacy_sql=N'BEGIN TRY BEGIN TRANSACTION; '
            +N'DISABLE TRIGGER '+QUOTENAME(CASE WHEN @pharmacy_table=N'inventory_movements'
                THEN N'trg_inventory_movements_append_only' ELSE N'trg_dispensation_items_append_only' END)
            +N' ON dbo.'+QUOTENAME(@pharmacy_table)+N'; '
            +N'UPDATE dbo.'+QUOTENAME(@pharmacy_table)+N' SET public_id=NEWID() WHERE public_id IS NULL; '
            +N'ENABLE TRIGGER '+QUOTENAME(CASE WHEN @pharmacy_table=N'inventory_movements'
                THEN N'trg_inventory_movements_append_only' ELSE N'trg_dispensation_items_append_only' END)
            +N' ON dbo.'+QUOTENAME(@pharmacy_table)+N'; COMMIT TRANSACTION; '
            +N'END TRY BEGIN CATCH IF XACT_STATE()<>0 ROLLBACK TRANSACTION; THROW; END CATCH;';
    END
    ELSE SET @pharmacy_sql=N'UPDATE dbo.'+QUOTENAME(@pharmacy_table)
        +N' SET public_id=NEWID() WHERE public_id IS NULL;';
    EXEC sys.sp_executesql @pharmacy_sql;
    IF EXISTS (SELECT 1 FROM sys.columns WHERE object_id=OBJECT_ID(N'dbo.'+@pharmacy_table)
        AND name=N'public_id' AND is_nullable=1)
    BEGIN
        SET @pharmacy_sql=N'ALTER TABLE dbo.'+QUOTENAME(@pharmacy_table)
            +N' ALTER COLUMN public_id uniqueidentifier NOT NULL;';
        EXEC sys.sp_executesql @pharmacy_sql;
    END;
    IF NOT EXISTS (SELECT 1 FROM sys.default_constraints
        WHERE parent_object_id=OBJECT_ID(N'dbo.'+@pharmacy_table)
          AND name=N'DF_'+@pharmacy_table+N'_public_id')
    BEGIN
        SET @pharmacy_sql=N'ALTER TABLE dbo.'+QUOTENAME(@pharmacy_table)
            +N' ADD CONSTRAINT '+QUOTENAME(N'DF_'+@pharmacy_table+N'_public_id')
            +N' DEFAULT NEWSEQUENTIALID() FOR public_id;';
        EXEC sys.sp_executesql @pharmacy_sql;
    END;
    IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id=OBJECT_ID(N'dbo.'+@pharmacy_table)
        AND name=N'UX_'+@pharmacy_table+N'_public_id')
    BEGIN
        SET @pharmacy_sql=N'CREATE UNIQUE INDEX '+QUOTENAME(N'UX_'+@pharmacy_table+N'_public_id')
            +N' ON dbo.'+QUOTENAME(@pharmacy_table)+N'(public_id);';
        EXEC sys.sp_executesql @pharmacy_sql;
    END;
    FETCH NEXT FROM pharmacy_public_ids INTO @pharmacy_table;
END;
CLOSE pharmacy_public_ids;
DEALLOCATE pharmacy_public_ids;
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'dbo.prescriptions') AND name = N'IX_prescriptions_expiry')
    CREATE INDEX IX_prescriptions_expiry ON dbo.prescriptions(status,valid_until,prescription_id)
    INCLUDE(branch_id,public_id);
GO

/*=============================================================================
  8. HÓA ĐƠN, THANH TOÁN VÀ HOÀN TIỀN
=============================================================================*/

IF OBJECT_ID(N'dbo.document_sequences', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.document_sequences
    (
        branch_id          bigint NOT NULL,
        document_type      varchar(20) NOT NULL,
        sequence_date      date NOT NULL,
        current_value      int NOT NULL,
        updated_at_utc     datetime2(3) NOT NULL CONSTRAINT DF_document_sequences_updated DEFAULT SYSUTCDATETIME(),
        CONSTRAINT PK_document_sequences PRIMARY KEY CLUSTERED (branch_id, document_type, sequence_date),
        CONSTRAINT FK_document_sequences_branch FOREIGN KEY (branch_id) REFERENCES dbo.branches(branch_id),
        CONSTRAINT CK_document_sequences_type CHECK (document_type IN ('PATIENT','APPOINTMENT','ENCOUNTER','PRESCRIPTION','DISPENSATION','INVOICE','PAYMENT','REFUND')),
        CONSTRAINT CK_document_sequences_value CHECK (current_value > 0)
    );
END;
GO

IF OBJECT_ID(N'dbo.invoices', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.invoices
    (
        invoice_id              bigint IDENTITY(1,1) NOT NULL,
        invoice_number          varchar(40) NOT NULL,
        encounter_id            bigint NOT NULL,
        patient_id              bigint NOT NULL,
        branch_id               bigint NOT NULL,
        supersedes_invoice_id   bigint NULL,
        status                  varchar(20) NOT NULL CONSTRAINT DF_invoices_status DEFAULT ('DRAFT'),
        subtotal_amount         decimal(19,2) NOT NULL CONSTRAINT DF_invoices_subtotal DEFAULT (0),
        discount_amount         decimal(19,2) NOT NULL CONSTRAINT DF_invoices_discount DEFAULT (0),
        tax_amount              decimal(19,2) NOT NULL CONSTRAINT DF_invoices_tax DEFAULT (0),
        total_amount            AS CONVERT(decimal(19,2), subtotal_amount - discount_amount + tax_amount) PERSISTED,
        insurance_amount        decimal(19,2) NOT NULL CONSTRAINT DF_invoices_insurance DEFAULT (0),
        patient_payable_amount  AS CONVERT(decimal(19,2), subtotal_amount - discount_amount + tax_amount - insurance_amount) PERSISTED,
        issued_at_utc           datetime2(3) NULL,
        due_at_utc              datetime2(3) NULL,
        voided_at_utc           datetime2(3) NULL,
        voided_by_user_id       bigint NULL,
        void_reason             nvarchar(500) NULL,
        created_by_user_id      bigint NOT NULL,
        created_at_utc          datetime2(3) NOT NULL CONSTRAINT DF_invoices_created DEFAULT SYSUTCDATETIME(),
        updated_at_utc          datetime2(3) NOT NULL CONSTRAINT DF_invoices_updated DEFAULT SYSUTCDATETIME(),
        is_active_invoice       bit NOT NULL CONSTRAINT DF_invoices_active DEFAULT (1),
        row_ver                 rowversion NOT NULL,
        CONSTRAINT PK_invoices PRIMARY KEY CLUSTERED (invoice_id),
        CONSTRAINT FK_invoices_encounter FOREIGN KEY (encounter_id) REFERENCES dbo.encounters(encounter_id),
        CONSTRAINT FK_invoices_patient FOREIGN KEY (patient_id) REFERENCES dbo.patients(patient_id),
        CONSTRAINT FK_invoices_branch FOREIGN KEY (branch_id) REFERENCES dbo.branches(branch_id),
        CONSTRAINT FK_invoices_superseded FOREIGN KEY (supersedes_invoice_id) REFERENCES dbo.invoices(invoice_id),
        CONSTRAINT FK_invoices_voider FOREIGN KEY (voided_by_user_id) REFERENCES dbo.users(user_id),
        CONSTRAINT FK_invoices_creator FOREIGN KEY (created_by_user_id) REFERENCES dbo.users(user_id),
        CONSTRAINT UQ_invoices_number UNIQUE (invoice_number),
        CONSTRAINT CK_invoices_status CHECK (status IN ('DRAFT','ISSUED','PARTIALLY_PAID','PAID','VOID')),
        CONSTRAINT CK_invoices_amounts CHECK
            (subtotal_amount >= 0 AND discount_amount >= 0 AND discount_amount <= subtotal_amount
             AND tax_amount >= 0 AND insurance_amount >= 0
             AND insurance_amount <= subtotal_amount - discount_amount + tax_amount),
        CONSTRAINT CK_invoices_issued CHECK
            ((status IN ('ISSUED','PARTIALLY_PAID','PAID') AND issued_at_utc IS NOT NULL)
             OR status NOT IN ('ISSUED','PARTIALLY_PAID','PAID')),
        CONSTRAINT CK_invoices_void CHECK
            ((status = 'VOID' AND voided_at_utc IS NOT NULL AND voided_by_user_id IS NOT NULL AND void_reason IS NOT NULL)
             OR status <> 'VOID'),
        CONSTRAINT CK_invoices_active CHECK
            ((status = 'VOID' AND is_active_invoice = 0)
             OR (status <> 'VOID' AND is_active_invoice = 1))
    );
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'dbo.invoices') AND name = N'UX_invoices_active_encounter')
    CREATE UNIQUE INDEX UX_invoices_active_encounter ON dbo.invoices(encounter_id)
    WHERE is_active_invoice = 1;
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'dbo.invoices') AND name = N'UX_invoices_supersedes')
    CREATE UNIQUE INDEX UX_invoices_supersedes ON dbo.invoices(supersedes_invoice_id)
    WHERE supersedes_invoice_id IS NOT NULL;
GO

IF OBJECT_ID(N'dbo.invoice_items', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.invoice_items
    (
        invoice_item_id        bigint IDENTITY(1,1) NOT NULL,
        invoice_id             bigint NOT NULL,
        item_type              varchar(20) NOT NULL,
        encounter_service_id   bigint NULL,
        dispensation_item_id   bigint NULL,
        item_code_snapshot     varchar(40) NULL,
        item_name_snapshot     nvarchar(300) NOT NULL,
        quantity               decimal(18,3) NOT NULL,
        unit_price             decimal(19,2) NOT NULL,
        discount_amount        decimal(19,2) NOT NULL CONSTRAINT DF_invoice_items_discount DEFAULT (0),
        tax_rate_percent       decimal(7,4) NOT NULL CONSTRAINT DF_invoice_items_tax DEFAULT (0),
        line_subtotal          AS CONVERT(decimal(19,2), ROUND(quantity * unit_price, 2)) PERSISTED,
        line_tax               AS CONVERT(decimal(19,2), ROUND((quantity * unit_price - discount_amount) * tax_rate_percent / 100, 2)) PERSISTED,
        line_total             AS CONVERT(decimal(19,2), ROUND(quantity * unit_price - discount_amount
                                      + (quantity * unit_price - discount_amount) * tax_rate_percent / 100, 2)) PERSISTED,
        created_at_utc         datetime2(3) NOT NULL CONSTRAINT DF_invoice_items_created DEFAULT SYSUTCDATETIME(),
        row_ver                rowversion NOT NULL,
        CONSTRAINT PK_invoice_items PRIMARY KEY CLUSTERED (invoice_item_id),
        CONSTRAINT FK_invoice_items_invoice FOREIGN KEY (invoice_id) REFERENCES dbo.invoices(invoice_id),
        CONSTRAINT FK_invoice_items_service FOREIGN KEY (encounter_service_id)
            REFERENCES dbo.encounter_services(encounter_service_id),
        CONSTRAINT FK_invoice_items_dispense FOREIGN KEY (dispensation_item_id)
            REFERENCES dbo.dispensation_items(dispensation_item_id),
        CONSTRAINT CK_invoice_items_type CHECK (item_type IN ('SERVICE','MEDICINE','OTHER')),
        CONSTRAINT CK_invoice_items_source CHECK
        (
            (item_type = 'SERVICE' AND encounter_service_id IS NOT NULL AND dispensation_item_id IS NULL)
            OR (item_type = 'MEDICINE' AND encounter_service_id IS NULL AND dispensation_item_id IS NOT NULL)
            OR (item_type = 'OTHER' AND encounter_service_id IS NULL AND dispensation_item_id IS NULL)
        ),
        CONSTRAINT CK_invoice_items_quantity CHECK (quantity > 0),
        CONSTRAINT CK_invoice_items_price CHECK (unit_price >= 0),
        CONSTRAINT CK_invoice_items_discount CHECK
            (discount_amount >= 0 AND discount_amount <= quantity * unit_price),
        CONSTRAINT CK_invoice_items_tax CHECK (tax_rate_percent BETWEEN 0 AND 100)
    );
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'dbo.invoice_items') AND name = N'UX_invoice_items_service')
    CREATE UNIQUE INDEX UX_invoice_items_service ON dbo.invoice_items(invoice_id, encounter_service_id)
    WHERE encounter_service_id IS NOT NULL;
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'dbo.invoice_items') AND name = N'UX_invoice_items_dispense')
    CREATE UNIQUE INDEX UX_invoice_items_dispense ON dbo.invoice_items(invoice_id, dispensation_item_id)
    WHERE dispensation_item_id IS NOT NULL;
GO

IF OBJECT_ID(N'dbo.payments', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.payments
    (
        payment_id             bigint IDENTITY(1,1) NOT NULL,
        payment_number         varchar(40) NOT NULL,
        branch_id              bigint NOT NULL,
        patient_id             bigint NOT NULL,
        amount                 decimal(19,2) NOT NULL,
        payment_method         varchar(20) NOT NULL,
        status                 varchar(20) NOT NULL CONSTRAINT DF_payments_status DEFAULT ('SUCCEEDED'),
        external_transaction_id nvarchar(150) NULL,
        idempotency_key        uniqueidentifier NOT NULL,
        paid_at_utc            datetime2(3) NOT NULL CONSTRAINT DF_payments_paid DEFAULT SYSUTCDATETIME(),
        received_by_user_id    bigint NOT NULL,
        notes                  nvarchar(500) NULL,
        created_at_utc         datetime2(3) NOT NULL CONSTRAINT DF_payments_created DEFAULT SYSUTCDATETIME(),
        CONSTRAINT PK_payments PRIMARY KEY CLUSTERED (payment_id),
        CONSTRAINT FK_payments_branch FOREIGN KEY (branch_id) REFERENCES dbo.branches(branch_id),
        CONSTRAINT FK_payments_patient FOREIGN KEY (patient_id) REFERENCES dbo.patients(patient_id),
        CONSTRAINT FK_payments_user FOREIGN KEY (received_by_user_id) REFERENCES dbo.users(user_id),
        CONSTRAINT UQ_payments_number UNIQUE (payment_number),
        CONSTRAINT UQ_payments_idempotency UNIQUE (idempotency_key),
        CONSTRAINT CK_payments_amount CHECK (amount > 0),
        CONSTRAINT CK_payments_method CHECK (payment_method IN ('CASH','CARD','BANK_TRANSFER','EWALLET','OTHER')),
        CONSTRAINT CK_payments_status CHECK (status IN ('PENDING','SUCCEEDED','FAILED','VOIDED')),
        CONSTRAINT CK_payments_external CHECK
            (payment_method = 'CASH' OR external_transaction_id IS NOT NULL)
    );
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'dbo.payments') AND name = N'UX_payments_external')
    CREATE UNIQUE INDEX UX_payments_external
    ON dbo.payments(payment_method, external_transaction_id)
    WHERE external_transaction_id IS NOT NULL;
GO

IF OBJECT_ID(N'dbo.payment_allocations', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.payment_allocations
    (
        payment_allocation_id bigint IDENTITY(1,1) NOT NULL,
        payment_id            bigint NOT NULL,
        invoice_id            bigint NOT NULL,
        allocated_amount      decimal(19,2) NOT NULL,
        allocated_at_utc      datetime2(3) NOT NULL CONSTRAINT DF_payment_allocations_time DEFAULT SYSUTCDATETIME(),
        CONSTRAINT PK_payment_allocations PRIMARY KEY CLUSTERED (payment_allocation_id),
        CONSTRAINT FK_payment_allocations_payment FOREIGN KEY (payment_id) REFERENCES dbo.payments(payment_id),
        CONSTRAINT FK_payment_allocations_invoice FOREIGN KEY (invoice_id) REFERENCES dbo.invoices(invoice_id),
        CONSTRAINT UQ_payment_allocations UNIQUE (payment_id, invoice_id),
        CONSTRAINT CK_payment_allocations_amount CHECK (allocated_amount > 0)
    );
END;
GO

IF OBJECT_ID(N'dbo.payment_refunds', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.payment_refunds
    (
        payment_refund_id      bigint IDENTITY(1,1) NOT NULL,
        refund_number          varchar(40) NOT NULL,
        payment_id             bigint NOT NULL,
        amount                 decimal(19,2) NOT NULL,
        refund_method          varchar(20) NOT NULL,
        status                 varchar(20) NOT NULL CONSTRAINT DF_refunds_status DEFAULT ('SUCCEEDED'),
        external_transaction_id nvarchar(150) NULL,
        idempotency_key        uniqueidentifier NOT NULL,
        reason                 nvarchar(500) NOT NULL,
        refunded_by_user_id    bigint NOT NULL,
        refunded_at_utc        datetime2(3) NOT NULL CONSTRAINT DF_refunds_time DEFAULT SYSUTCDATETIME(),
        CONSTRAINT PK_payment_refunds PRIMARY KEY CLUSTERED (payment_refund_id),
        CONSTRAINT FK_refunds_payment FOREIGN KEY (payment_id) REFERENCES dbo.payments(payment_id),
        CONSTRAINT FK_refunds_user FOREIGN KEY (refunded_by_user_id) REFERENCES dbo.users(user_id),
        CONSTRAINT UQ_refunds_number UNIQUE (refund_number),
        CONSTRAINT UQ_refunds_idempotency UNIQUE (idempotency_key),
        CONSTRAINT CK_refunds_amount CHECK (amount > 0),
        CONSTRAINT CK_refunds_method CHECK (refund_method IN ('CASH','CARD','BANK_TRANSFER','EWALLET','OTHER')),
        CONSTRAINT CK_refunds_status CHECK (status IN ('PENDING','SUCCEEDED','FAILED')),
        CONSTRAINT CK_refunds_external CHECK
            (refund_method = 'CASH' OR external_transaction_id IS NOT NULL)
    );
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'dbo.payment_refunds') AND name = N'UX_refunds_external')
    CREATE UNIQUE INDEX UX_refunds_external
    ON dbo.payment_refunds(refund_method, external_transaction_id)
    WHERE external_transaction_id IS NOT NULL;
GO

IF OBJECT_ID(N'dbo.refund_allocations', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.refund_allocations
    (
        refund_allocation_id  bigint IDENTITY(1,1) NOT NULL,
        payment_refund_id     bigint NOT NULL,
        payment_allocation_id bigint NOT NULL,
        refunded_amount       decimal(19,2) NOT NULL,
        created_at_utc        datetime2(3) NOT NULL CONSTRAINT DF_refund_allocations_time DEFAULT SYSUTCDATETIME(),
        CONSTRAINT PK_refund_allocations PRIMARY KEY CLUSTERED (refund_allocation_id),
        CONSTRAINT FK_refund_allocations_refund FOREIGN KEY (payment_refund_id)
            REFERENCES dbo.payment_refunds(payment_refund_id),
        CONSTRAINT FK_refund_allocations_allocation FOREIGN KEY (payment_allocation_id)
            REFERENCES dbo.payment_allocations(payment_allocation_id),
        CONSTRAINT UQ_refund_allocations UNIQUE (payment_refund_id, payment_allocation_id),
        CONSTRAINT CK_refund_allocations_amount CHECK (refunded_amount > 0)
    );
END;
GO

IF OBJECT_ID(N'dbo.registration_prepayments', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.registration_prepayments
    (
        registration_prepayment_id bigint IDENTITY(1,1) NOT NULL,
        arrival_id bigint NOT NULL,
        encounter_id bigint NOT NULL,
        payment_id bigint NOT NULL,
        applied_invoice_id bigint NULL,
        created_at_utc datetime2(3) NOT NULL CONSTRAINT DF_registration_prepayments_created DEFAULT SYSUTCDATETIME(),
        CONSTRAINT PK_registration_prepayments PRIMARY KEY CLUSTERED (registration_prepayment_id),
        CONSTRAINT UQ_registration_prepayments_arrival UNIQUE (arrival_id),
        CONSTRAINT UQ_registration_prepayments_payment UNIQUE (payment_id),
        CONSTRAINT FK_registration_prepayments_arrival FOREIGN KEY (arrival_id) REFERENCES dbo.reception_arrivals(arrival_id),
        CONSTRAINT FK_registration_prepayments_encounter FOREIGN KEY (encounter_id) REFERENCES dbo.encounters(encounter_id),
        CONSTRAINT FK_registration_prepayments_payment FOREIGN KEY (payment_id) REFERENCES dbo.payments(payment_id),
        CONSTRAINT FK_registration_prepayments_invoice FOREIGN KEY (applied_invoice_id) REFERENCES dbo.invoices(invoice_id)
    );
END;
IF OBJECT_ID(N'dbo.encounter_service_prepayments', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.encounter_service_prepayments
    (
        encounter_service_prepayment_id bigint IDENTITY(1,1) NOT NULL,
        encounter_service_id bigint NOT NULL,
        payment_id bigint NOT NULL,
        applied_invoice_id bigint NULL,
        created_at_utc datetime2(3) NOT NULL
            CONSTRAINT DF_encounter_service_prepayments_created DEFAULT SYSUTCDATETIME(),
        CONSTRAINT PK_encounter_service_prepayments PRIMARY KEY CLUSTERED (encounter_service_prepayment_id),
        CONSTRAINT UQ_encounter_service_prepayments_service UNIQUE (encounter_service_id),
        CONSTRAINT UQ_encounter_service_prepayments_payment UNIQUE (payment_id),
        CONSTRAINT FK_encounter_service_prepayments_service FOREIGN KEY (encounter_service_id)
            REFERENCES dbo.encounter_services(encounter_service_id),
        CONSTRAINT FK_encounter_service_prepayments_payment FOREIGN KEY (payment_id)
            REFERENCES dbo.payments(payment_id),
        CONSTRAINT FK_encounter_service_prepayments_invoice FOREIGN KEY (applied_invoice_id)
            REFERENCES dbo.invoices(invoice_id)
    );
END;
IF OBJECT_ID(N'dbo.registration_refunds', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.registration_refunds
    (
        registration_refund_id bigint IDENTITY(1,1) NOT NULL,
        registration_prepayment_id bigint NOT NULL,
        payment_refund_id bigint NOT NULL,
        CONSTRAINT PK_registration_refunds PRIMARY KEY CLUSTERED (registration_refund_id),
        CONSTRAINT UQ_registration_refunds_payment_refund UNIQUE (payment_refund_id),
        CONSTRAINT FK_registration_refunds_prepayment FOREIGN KEY (registration_prepayment_id)
            REFERENCES dbo.registration_prepayments(registration_prepayment_id),
        CONSTRAINT FK_registration_refunds_refund FOREIGN KEY (payment_refund_id) REFERENCES dbo.payment_refunds(payment_refund_id)
    );
END;
GO

/* Slice 13: stable identifiers for every billing resource exposed by the API. */
DECLARE @billing_table sysname,@billing_sql nvarchar(max);
DECLARE billing_public_ids CURSOR LOCAL FAST_FORWARD FOR
    SELECT table_name FROM (VALUES
        (N'invoices'),(N'invoice_items'),(N'payments'),(N'payment_allocations'),
        (N'payment_refunds'),(N'refund_allocations')
    ) AS resources(table_name);
OPEN billing_public_ids;
FETCH NEXT FROM billing_public_ids INTO @billing_table;
WHILE @@FETCH_STATUS=0
BEGIN
    IF COL_LENGTH(N'dbo.'+@billing_table,N'public_id') IS NULL
    BEGIN
        SET @billing_sql=N'ALTER TABLE dbo.'+QUOTENAME(@billing_table)
            +N' ADD public_id uniqueidentifier NULL;';
        EXEC sys.sp_executesql @billing_sql;
    END;
    IF @billing_table IN (N'invoice_items',N'payment_allocations',N'refund_allocations')
       AND OBJECT_ID(N'dbo.'+CASE @billing_table WHEN N'invoice_items' THEN N'trg_invoice_items_guard_and_totals'
           WHEN N'payment_allocations' THEN N'trg_financial_allocations_append_only'
           ELSE N'trg_refund_allocations_append_only' END,N'TR') IS NOT NULL
    BEGIN
        SET @billing_sql=N'BEGIN TRY BEGIN TRANSACTION; DISABLE TRIGGER '
          +QUOTENAME(CASE @billing_table WHEN N'invoice_items' THEN N'trg_invoice_items_guard_and_totals'
            WHEN N'payment_allocations' THEN N'trg_financial_allocations_append_only'
            ELSE N'trg_refund_allocations_append_only' END)
          +N' ON dbo.'+QUOTENAME(@billing_table)+N'; UPDATE dbo.'+QUOTENAME(@billing_table)
          +N' SET public_id=NEWID() WHERE public_id IS NULL; ENABLE TRIGGER '
          +QUOTENAME(CASE @billing_table WHEN N'invoice_items' THEN N'trg_invoice_items_guard_and_totals'
            WHEN N'payment_allocations' THEN N'trg_financial_allocations_append_only'
            ELSE N'trg_refund_allocations_append_only' END)
          +N' ON dbo.'+QUOTENAME(@billing_table)+N'; COMMIT TRANSACTION; '
          +N'END TRY BEGIN CATCH IF XACT_STATE()<>0 ROLLBACK TRANSACTION; THROW; END CATCH;';
    END
    ELSE SET @billing_sql=N'IF EXISTS (SELECT 1 FROM dbo.'+QUOTENAME(@billing_table)
        +N' WHERE public_id IS NULL) UPDATE dbo.'+QUOTENAME(@billing_table)
        +N' SET public_id=NEWID() WHERE public_id IS NULL;';
    EXEC sys.sp_executesql @billing_sql;
    IF EXISTS (SELECT 1 FROM sys.columns WHERE object_id=OBJECT_ID(N'dbo.'+@billing_table)
        AND name=N'public_id' AND is_nullable=1)
    BEGIN
        SET @billing_sql=N'ALTER TABLE dbo.'+QUOTENAME(@billing_table)
            +N' ALTER COLUMN public_id uniqueidentifier NOT NULL;';
        EXEC sys.sp_executesql @billing_sql;
    END;
    IF NOT EXISTS (SELECT 1 FROM sys.default_constraints
        WHERE parent_object_id=OBJECT_ID(N'dbo.'+@billing_table)
          AND name=N'DF_'+@billing_table+N'_public_id')
    BEGIN
        SET @billing_sql=N'ALTER TABLE dbo.'+QUOTENAME(@billing_table)
            +N' ADD CONSTRAINT '+QUOTENAME(N'DF_'+@billing_table+N'_public_id')
            +N' DEFAULT NEWSEQUENTIALID() FOR public_id;';
        EXEC sys.sp_executesql @billing_sql;
    END;
    IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id=OBJECT_ID(N'dbo.'+@billing_table)
        AND name=N'UX_'+@billing_table+N'_public_id')
    BEGIN
        SET @billing_sql=N'CREATE UNIQUE INDEX '+QUOTENAME(N'UX_'+@billing_table+N'_public_id')
            +N' ON dbo.'+QUOTENAME(@billing_table)+N'(public_id);';
        EXEC sys.sp_executesql @billing_sql;
    END;
    FETCH NEXT FROM billing_public_ids INTO @billing_table;
END;
CLOSE billing_public_ids;
DEALLOCATE billing_public_ids;
GO

/*=============================================================================
  9. THÔNG BÁO, OUTBOX, IDEMPOTENCY VÀ AUDIT APPEND-ONLY
=============================================================================*/

IF OBJECT_ID(N'dbo.notifications', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.notifications
    (
        notification_id    bigint IDENTITY(1,1) NOT NULL,
        user_id             bigint NULL,
        patient_id          bigint NULL,
        channel             varchar(20) NOT NULL,
        template_code       varchar(50) NOT NULL,
        recipient           nvarchar(254) NOT NULL,
        subject             nvarchar(300) NULL,
        body                nvarchar(max) NOT NULL,
        payload_json        nvarchar(max) NULL,
        status              varchar(20) NOT NULL CONSTRAINT DF_notifications_status DEFAULT ('PENDING'),
        scheduled_at_utc    datetime2(3) NOT NULL CONSTRAINT DF_notifications_scheduled DEFAULT SYSUTCDATETIME(),
        sent_at_utc         datetime2(3) NULL,
        retry_count         smallint NOT NULL CONSTRAINT DF_notifications_retry DEFAULT (0),
        last_error          nvarchar(1000) NULL,
        created_at_utc      datetime2(3) NOT NULL CONSTRAINT DF_notifications_created DEFAULT SYSUTCDATETIME(),
        CONSTRAINT PK_notifications PRIMARY KEY CLUSTERED (notification_id),
        CONSTRAINT FK_notifications_user FOREIGN KEY (user_id) REFERENCES dbo.users(user_id),
        CONSTRAINT FK_notifications_patient FOREIGN KEY (patient_id) REFERENCES dbo.patients(patient_id),
        CONSTRAINT CK_notifications_channel CHECK (channel IN ('EMAIL','SMS','PUSH','IN_APP')),
        CONSTRAINT CK_notifications_status CHECK (status IN ('PENDING','PROCESSING','SENT','FAILED','CANCELLED')),
        CONSTRAINT CK_notifications_payload CHECK (payload_json IS NULL OR ISJSON(payload_json) = 1),
        CONSTRAINT CK_notifications_retry CHECK (retry_count >= 0)
    );
END;
GO

IF OBJECT_ID(N'dbo.outbox_events', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.outbox_events
    (
        outbox_event_id     bigint IDENTITY(1,1) NOT NULL,
        aggregate_type      varchar(50) NOT NULL,
        aggregate_id        varchar(100) NOT NULL,
        event_type          varchar(100) NOT NULL,
        payload_json        nvarchar(max) NOT NULL,
        occurred_at_utc     datetime2(3) NOT NULL CONSTRAINT DF_outbox_occurred DEFAULT SYSUTCDATETIME(),
        published_at_utc    datetime2(3) NULL,
        attempt_count       smallint NOT NULL CONSTRAINT DF_outbox_attempt DEFAULT (0),
        last_error          nvarchar(1000) NULL,
        CONSTRAINT PK_outbox_events PRIMARY KEY CLUSTERED (outbox_event_id),
        CONSTRAINT CK_outbox_json CHECK (ISJSON(payload_json) = 1),
        CONSTRAINT CK_outbox_attempt CHECK (attempt_count >= 0)
    );
END;
GO

/* Slice 15: stable envelopes, dedupe, leases and dead-letter metadata. */
IF COL_LENGTH(N'dbo.outbox_events',N'event_id') IS NULL
    ALTER TABLE dbo.outbox_events ADD event_id uniqueidentifier NOT NULL
      CONSTRAINT DF_outbox_event_id DEFAULT NEWSEQUENTIALID() WITH VALUES;
IF COL_LENGTH(N'dbo.outbox_events',N'schema_version') IS NULL
    ALTER TABLE dbo.outbox_events ADD schema_version smallint NOT NULL
      CONSTRAINT DF_outbox_schema_version DEFAULT (1) WITH VALUES;
IF COL_LENGTH(N'dbo.outbox_events',N'producer') IS NULL
    ALTER TABLE dbo.outbox_events ADD producer varchar(80) NOT NULL
      CONSTRAINT DF_outbox_producer DEFAULT ('clinic-service') WITH VALUES;
IF COL_LENGTH(N'dbo.outbox_events',N'correlation_id') IS NULL
    ALTER TABLE dbo.outbox_events ADD correlation_id uniqueidentifier NULL;
IF COL_LENGTH(N'dbo.outbox_events',N'causation_id') IS NULL
    ALTER TABLE dbo.outbox_events ADD causation_id uniqueidentifier NULL;
IF COL_LENGTH(N'dbo.outbox_events',N'dedupe_key') IS NULL
    ALTER TABLE dbo.outbox_events ADD dedupe_key varchar(200) NULL;
IF COL_LENGTH(N'dbo.outbox_events',N'next_attempt_at_utc') IS NULL
    ALTER TABLE dbo.outbox_events ADD next_attempt_at_utc datetime2(3) NOT NULL
      CONSTRAINT DF_outbox_next_attempt DEFAULT SYSUTCDATETIME() WITH VALUES;
IF COL_LENGTH(N'dbo.outbox_events',N'locked_by') IS NULL
    ALTER TABLE dbo.outbox_events ADD locked_by uniqueidentifier NULL;
IF COL_LENGTH(N'dbo.outbox_events',N'locked_until_utc') IS NULL
    ALTER TABLE dbo.outbox_events ADD locked_until_utc datetime2(3) NULL;
IF COL_LENGTH(N'dbo.outbox_events',N'dead_lettered_at_utc') IS NULL
    ALTER TABLE dbo.outbox_events ADD dead_lettered_at_utc datetime2(3) NULL;
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id=OBJECT_ID(N'dbo.outbox_events') AND name=N'UX_outbox_event_id')
    CREATE UNIQUE INDEX UX_outbox_event_id ON dbo.outbox_events(event_id);
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id=OBJECT_ID(N'dbo.outbox_events') AND name=N'UX_outbox_dedupe_key')
    CREATE UNIQUE INDEX UX_outbox_dedupe_key ON dbo.outbox_events(dedupe_key) WHERE dedupe_key IS NOT NULL;
IF NOT EXISTS (SELECT 1 FROM sys.check_constraints WHERE parent_object_id=OBJECT_ID(N'dbo.outbox_events') AND name=N'CK_outbox_schema_version')
    ALTER TABLE dbo.outbox_events ADD CONSTRAINT CK_outbox_schema_version CHECK(schema_version>0);
GO

IF COL_LENGTH(N'dbo.notifications',N'public_id') IS NULL
    ALTER TABLE dbo.notifications ADD public_id uniqueidentifier NOT NULL
      CONSTRAINT DF_notifications_public_id DEFAULT NEWSEQUENTIALID() WITH VALUES;
IF COL_LENGTH(N'dbo.notifications',N'source_event_id') IS NULL
    ALTER TABLE dbo.notifications ADD source_event_id uniqueidentifier NULL;
IF COL_LENGTH(N'dbo.notifications',N'dedupe_key') IS NULL
    ALTER TABLE dbo.notifications ADD dedupe_key varchar(200) NULL;
IF COL_LENGTH(N'dbo.notifications',N'next_attempt_at_utc') IS NULL
    ALTER TABLE dbo.notifications ADD next_attempt_at_utc datetime2(3) NOT NULL
      CONSTRAINT DF_notifications_next_attempt DEFAULT SYSUTCDATETIME() WITH VALUES;
IF COL_LENGTH(N'dbo.notifications',N'locked_by') IS NULL
    ALTER TABLE dbo.notifications ADD locked_by uniqueidentifier NULL;
IF COL_LENGTH(N'dbo.notifications',N'locked_until_utc') IS NULL
    ALTER TABLE dbo.notifications ADD locked_until_utc datetime2(3) NULL;
IF COL_LENGTH(N'dbo.notifications',N'dead_lettered_at_utc') IS NULL
    ALTER TABLE dbo.notifications ADD dead_lettered_at_utc datetime2(3) NULL;
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id=OBJECT_ID(N'dbo.notifications') AND name=N'UX_notifications_public_id')
    CREATE UNIQUE INDEX UX_notifications_public_id ON dbo.notifications(public_id);
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id=OBJECT_ID(N'dbo.notifications') AND name=N'UX_notifications_dedupe_key')
    CREATE UNIQUE INDEX UX_notifications_dedupe_key ON dbo.notifications(dedupe_key) WHERE dedupe_key IS NOT NULL;
IF NOT EXISTS (SELECT 1 FROM sys.foreign_keys WHERE parent_object_id=OBJECT_ID(N'dbo.notifications') AND name=N'FK_notifications_source_event')
    ALTER TABLE dbo.notifications ADD CONSTRAINT FK_notifications_source_event
      FOREIGN KEY(source_event_id) REFERENCES dbo.outbox_events(event_id);
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'dbo.outbox_events') AND name = N'IX_outbox_pending')
    CREATE INDEX IX_outbox_pending ON dbo.outbox_events(published_at_utc, outbox_event_id)
    INCLUDE (event_type, attempt_count) WHERE published_at_utc IS NULL;
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id=OBJECT_ID(N'dbo.outbox_events') AND name=N'IX_outbox_dispatch')
    CREATE INDEX IX_outbox_dispatch ON dbo.outbox_events(next_attempt_at_utc,outbox_event_id)
      INCLUDE(event_id,event_type,locked_until_utc,attempt_count)
      WHERE published_at_utc IS NULL AND dead_lettered_at_utc IS NULL;
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id=OBJECT_ID(N'dbo.notifications') AND name=N'IX_notifications_dispatch')
    CREATE INDEX IX_notifications_dispatch ON dbo.notifications(status,next_attempt_at_utc,notification_id)
      INCLUDE(public_id,locked_until_utc,retry_count)
      WHERE dead_lettered_at_utc IS NULL;
GO

IF OBJECT_ID(N'dbo.idempotency_requests', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.idempotency_requests
    (
        idempotency_request_id bigint IDENTITY(1,1) NOT NULL,
        actor_user_id          bigint NOT NULL,
        operation_code         varchar(80) NOT NULL,
        idempotency_key        uniqueidentifier NOT NULL,
        request_hash           binary(32) NOT NULL,
        status                 varchar(20) NOT NULL CONSTRAINT DF_idempotency_status DEFAULT ('PROCESSING'),
        resource_type          varchar(50) NULL,
        resource_id            bigint NULL,
        response_json          nvarchar(max) NULL,
        created_at_utc         datetime2(3) NOT NULL CONSTRAINT DF_idempotency_created DEFAULT SYSUTCDATETIME(),
        completed_at_utc       datetime2(3) NULL,
        expires_at_utc         datetime2(3) NOT NULL,
        CONSTRAINT PK_idempotency_requests PRIMARY KEY CLUSTERED (idempotency_request_id),
        CONSTRAINT FK_idempotency_actor FOREIGN KEY (actor_user_id) REFERENCES dbo.users(user_id),
        CONSTRAINT UQ_idempotency_scope UNIQUE (actor_user_id, operation_code, idempotency_key),
        CONSTRAINT CK_idempotency_status CHECK (status IN ('PROCESSING','COMPLETED','FAILED')),
        CONSTRAINT CK_idempotency_json CHECK (response_json IS NULL OR ISJSON(response_json) = 1),
        CONSTRAINT CK_idempotency_expiry CHECK (expires_at_utc > created_at_utc)
    );
END;
GO

IF OBJECT_ID(N'dbo.audit_logs', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.audit_logs
    (
        audit_log_id       bigint IDENTITY(1,1) NOT NULL,
        actor_user_id      bigint NULL,
        branch_id          bigint NULL,
        action_code        varchar(100) NOT NULL,
        entity_type        varchar(50) NOT NULL,
        entity_id          varchar(100) NOT NULL,
        old_values_json    nvarchar(max) NULL,
        new_values_json    nvarchar(max) NULL,
        request_id         uniqueidentifier NULL,
        ip_address         varchar(45) NULL,
        user_agent         nvarchar(500) NULL,
        occurred_at_utc    datetime2(3) NOT NULL CONSTRAINT DF_audit_logs_time DEFAULT SYSUTCDATETIME(),
        previous_hash      binary(32) NULL,
        record_hash        binary(32) NULL,
        CONSTRAINT PK_audit_logs PRIMARY KEY CLUSTERED (audit_log_id),
        CONSTRAINT FK_audit_logs_actor FOREIGN KEY (actor_user_id) REFERENCES dbo.users(user_id),
        CONSTRAINT FK_audit_logs_branch FOREIGN KEY (branch_id) REFERENCES dbo.branches(branch_id),
        CONSTRAINT CK_audit_old_json CHECK (old_values_json IS NULL OR ISJSON(old_values_json) = 1),
        CONSTRAINT CK_audit_new_json CHECK (new_values_json IS NULL OR ISJSON(new_values_json) = 1)
    );
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'dbo.audit_logs') AND name = N'IX_audit_entity')
    CREATE INDEX IX_audit_entity ON dbo.audit_logs(entity_type, entity_id, occurred_at_utc DESC);
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'dbo.audit_logs') AND name = N'IX_audit_actor')
    CREATE INDEX IX_audit_actor ON dbo.audit_logs(actor_user_id, occurred_at_utc DESC);
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'dbo.audit_logs') AND name = N'IX_audit_branch_time')
    CREATE INDEX IX_audit_branch_time ON dbo.audit_logs(branch_id, occurred_at_utc DESC, audit_log_id DESC)
    INCLUDE (action_code, entity_type, entity_id, actor_user_id, request_id);
GO

/*=============================================================================
  10. DỮ LIỆU NỀN TỐI THIỂU (IDEMPOTENT)
=============================================================================*/

INSERT dbo.branches
    (branch_code, branch_name, address_line, province, timezone_name,
     booking_horizon_days, online_hold_minutes, cancellation_deadline_minutes)
SELECT 'MAIN', N'Phòng khám chính', N'Cập nhật địa chỉ phòng khám', N'TP. Hồ Chí Minh',
       N'SE Asia Standard Time', 60, 15, 120
WHERE NOT EXISTS (SELECT 1 FROM dbo.branches WHERE branch_code = 'MAIN');

INSERT dbo.specialties (specialty_code, specialty_name, description, is_active)
SELECT 'GENERAL', N'Đa khoa', N'Khám và tư vấn sức khỏe tổng quát', 1
WHERE NOT EXISTS (SELECT 1 FROM dbo.specialties WHERE specialty_code = 'GENERAL');

INSERT dbo.service_categories (category_code, category_name, display_order, is_active)
SELECT v.category_code, v.category_name, v.display_order, 1
FROM (VALUES
    ('CONSULTATION', N'Khám bệnh', 10),
    ('LAB',          N'Xét nghiệm', 20),
    ('IMAGING',      N'Chẩn đoán hình ảnh', 30),
    ('PROCEDURE',    N'Thủ thuật', 40),
    ('OTHER',        N'Dịch vụ khác', 90)
) v(category_code, category_name, display_order)
WHERE NOT EXISTS
    (SELECT 1 FROM dbo.service_categories x WHERE x.category_code = v.category_code);

INSERT dbo.services
    (service_category_id, specialty_id, service_code, service_name, service_type,
     default_duration_min, current_price, requires_doctor, is_active)
SELECT sc.service_category_id, sp.specialty_id, 'CONSULT_GENERAL',
       N'Khám đa khoa', 'CONSULTATION', 30, 200000, 1, 1
FROM dbo.service_categories sc
CROSS JOIN dbo.specialties sp
WHERE sc.category_code = 'CONSULTATION'
  AND sp.specialty_code = 'GENERAL'
  AND NOT EXISTS (SELECT 1 FROM dbo.services WHERE service_code = 'CONSULT_GENERAL');

INSERT dbo.service_branch_prices
    (branch_id, service_id, price_amount, currency_code, effective_from, is_available)
SELECT b.branch_id, s.service_id, s.current_price, 'VND', CONVERT(date, '20000101'), 1
FROM dbo.branches b
JOIN dbo.services s ON s.service_code = 'CONSULT_GENERAL'
WHERE b.branch_code = 'MAIN'
  AND NOT EXISTS
      (SELECT 1 FROM dbo.service_branch_prices p
       WHERE p.branch_id = b.branch_id AND p.service_id = s.service_id);

INSERT dbo.rooms (branch_id, room_code, room_name, room_type, capacity, is_active)
SELECT b.branch_id, v.room_code, v.room_name, v.room_type, 1, 1
FROM dbo.branches b
CROSS JOIN (VALUES
    ('CONSULT-01', N'Phòng khám 01', 'CONSULTATION'),
    ('PHARMACY-01', N'Nhà thuốc', 'PHARMACY')
) v(room_code, room_name, room_type)
WHERE b.branch_code = 'MAIN'
  AND NOT EXISTS
      (SELECT 1 FROM dbo.rooms r WHERE r.branch_id = b.branch_id AND r.room_code = v.room_code);

INSERT dbo.inventory_locations
    (branch_id, location_code, location_name, location_type, is_dispensing, is_active)
SELECT b.branch_id, v.location_code, v.location_name, v.location_type, v.is_dispensing, 1
FROM dbo.branches b
CROSS JOIN (VALUES
    ('MAIN-WH', N'Kho chính', 'WAREHOUSE', CONVERT(bit,0)),
    ('MAIN-PH', N'Quầy cấp thuốc', 'PHARMACY', CONVERT(bit,1)),
    ('MAIN-QA', N'Kho cách ly', 'QUARANTINE', CONVERT(bit,0))
) v(location_code, location_name, location_type, is_dispensing)
WHERE b.branch_code = 'MAIN'
  AND NOT EXISTS
      (SELECT 1 FROM dbo.inventory_locations l
       WHERE l.branch_id = b.branch_id AND l.location_code = v.location_code);
GO

INSERT dbo.roles (role_code, role_name, description, is_system, is_active)
SELECT v.role_code, v.role_name, v.description, 1, 1
FROM (VALUES
    ('ADMIN',        N'Quản trị viên',       N'Quản trị toàn hệ thống'),
    ('MANAGER',      N'Quản lý phòng khám',  N'Quản lý vận hành theo chi nhánh'),
    ('DOCTOR',       N'Bác sĩ',              N'Khám, kê đơn và ký hồ sơ'),
    ('NURSE',        N'Điều dưỡng',           N'Tiếp nhận, sinh hiệu và hỗ trợ khám'),
    ('RECEPTIONIST', N'Lễ tân',               N'Lịch hẹn, tiếp nhận và hàng đợi'),
    ('PHARMACIST',   N'Dược sĩ',              N'Quản lý và cấp phát thuốc'),
    ('CASHIER',      N'Thu ngân',             N'Hóa đơn và thanh toán'),
    ('LAB_TECH',     N'Kỹ thuật viên',        N'Thực hiện dịch vụ và nhập kết quả'),
    ('PATIENT',      N'Bệnh nhân',            N'Đặt và quản lý lịch cá nhân')
) v(role_code, role_name, description)
WHERE NOT EXISTS (SELECT 1 FROM dbo.roles r WHERE r.role_code = v.role_code);

INSERT dbo.permissions (permission_code, permission_name, module_code, description)
SELECT v.permission_code, v.permission_name, v.module_code, v.description
FROM (VALUES
    ('USERS_MANAGE',          N'Quản lý tài khoản',             'SECURITY',   N'Tạo, khóa và cập nhật tài khoản'),
    ('ROLES_MANAGE',          N'Quản lý phân quyền',             'SECURITY',   N'Gán và thu hồi vai trò'),
    ('MASTER_DATA_MANAGE',    N'Quản lý danh mục',               'MASTER',     N'Chi nhánh, phòng, dịch vụ và thuốc'),
    ('PATIENTS_MANAGE',       N'Quản lý bệnh nhân',              'PATIENT',    N'Tạo và cập nhật hồ sơ hành chính'),
    ('PATIENTS_MERGE',        N'Gộp hồ sơ bệnh nhân',            'PATIENT',    N'Gộp trùng có bảo toàn lịch sử và audit'),
    ('PATIENTS_VIEW',         N'Xem hồ sơ bệnh nhân',            'PATIENT',    N'Tra cứu bệnh nhân theo phạm vi'),
    ('PATIENT_PORTAL_LINK_MANAGE', N'Duyệt liên kết cổng bệnh nhân', 'PATIENT', N'Duyệt, từ chối và thu hồi quyền truy cập hồ sơ'),
    ('APPOINTMENTS_SELF',     N'Đặt lịch cá nhân',               'SCHEDULE',   N'Đặt/hủy lịch cho hồ sơ được ủy quyền'),
    ('APPOINTMENTS_MANAGE',   N'Quản lý lịch hẹn',               'SCHEDULE',   N'Đặt, xác nhận, đổi và hủy lịch'),
    ('APPOINTMENTS_EXPIRE',   N'Hết hạn giữ chỗ',                'SCHEDULE',   N'Tác vụ nền giải phóng lịch chờ'),
    ('SCHEDULES_MANAGE',      N'Quản lý ca và slot',             'SCHEDULE',   N'Quản lý lịch bác sĩ và sinh slot'),
    ('QUEUE_MANAGE',          N'Quản lý hàng đợi',               'QUEUE',      N'Phát số và gọi bệnh nhân'),
    ('QUEUE_SESSION_MANAGE',  N'Kết ca hàng đợi',                 'QUEUE',      N'Đóng và mở lại phiên hàng đợi có audit'),
    ('ENCOUNTERS_CREATE',     N'Tạo lượt khám',                  'CLINICAL',   N'Check-in và tiếp nhận walk-in'),
    ('ENCOUNTERS_CLINICAL',   N'Ghi hồ sơ khám',                 'CLINICAL',   N'Sinh hiệu, chẩn đoán, dịch vụ, kết quả'),
    ('ENCOUNTERS_QUEUE_BYPASS',N'Bỏ qua bước gọi số',            'CLINICAL',   N'Bắt đầu lượt đứng đầu khi ticket còn WAITING, có lý do'),
    ('ENCOUNTERS_SIGN',       N'Ký hồ sơ khám',                  'CLINICAL',   N'Ký và khóa hồ sơ lâm sàng'),
    ('ENCOUNTERS_AMEND',      N'Bổ sung hồ sơ đã ký',            'CLINICAL',   N'Ghi phụ lục nối chuỗi hash'),
    ('PRESCRIPTIONS_WRITE',   N'Kê đơn thuốc',                   'PHARMACY',   N'Tạo và phát hành đơn'),
    ('PRESCRIPTIONS_ALLERGY_OVERRIDE',N'Cho phép kê khi cảnh báo dị ứng', 'PHARMACY', N'Ghi lý do và audit khi override dị ứng hoạt chất'),
    ('PHARMACY_DISPENSE',     N'Cấp phát thuốc',                 'PHARMACY',   N'Cấp thuốc theo đơn và đảo sai sót'),
    ('PHARMACY_ALLERGY_OVERRIDE',N'Cho phép cấp khi cảnh báo dị ứng', 'PHARMACY', N'Xác nhận lại, ghi lý do và audit khi cấp thuốc có dị ứng'),
    ('INVENTORY_MANAGE',      N'Quản lý tồn kho',                'PHARMACY',   N'Nhập, điều chỉnh và chuyển kho'),
    ('BILLING_MANAGE',        N'Quản lý hóa đơn',                'BILLING',    N'Tạo, đồng bộ, phát hành và hủy hóa đơn'),
    ('PAYMENT_COLLECT',       N'Thu tiền',                       'BILLING',    N'Ghi nhận thanh toán'),
    ('PAYMENT_REFUND',        N'Hoàn tiền',                      'BILLING',    N'Hoàn tiền có đối soát'),
    ('REPORTS_VIEW',          N'Xem báo cáo',                    'REPORT',     N'Xem báo cáo vận hành và tài chính'),
    ('AUDIT_VIEW',            N'Xem nhật ký kiểm toán',          'AUDIT',      N'Tra cứu audit log'),
    ('DELIVERY_VIEW',         N'Xem xử lý nền',                  'OPERATIONS', N'Theo dõi sự kiện và thông báo lỗi'),
    ('DELIVERY_RETRY',        N'Gửi lại sự kiện lỗi',            'OPERATIONS', N'Đưa tác vụ lỗi trở lại hàng xử lý'),
    ('DELIVERY_RESOLVE',      N'Đóng thông báo lỗi',             'OPERATIONS', N'Đóng dead-letter đã đối chiếu mà không gửi lại')
) v(permission_code, permission_name, module_code, description)
WHERE NOT EXISTS
    (SELECT 1 FROM dbo.permissions p WHERE p.permission_code = v.permission_code);
GO

-- ADMIN luôn nhận toàn bộ permission hiện hữu; chạy lại file sau khi thêm permission mới.
INSERT dbo.role_permissions (role_id, permission_id)
SELECT r.role_id, p.permission_id
FROM dbo.roles r
CROSS JOIN dbo.permissions p
WHERE r.role_code = 'ADMIN'
  AND NOT EXISTS
      (SELECT 1 FROM dbo.role_permissions rp
       WHERE rp.role_id = r.role_id AND rp.permission_id = p.permission_id);

;WITH role_permission_seed AS
(
    SELECT * FROM (VALUES
        ('MANAGER','USERS_MANAGE'), ('MANAGER','MASTER_DATA_MANAGE'),
        ('MANAGER','PATIENTS_MANAGE'), ('MANAGER','PATIENTS_VIEW'),
        ('MANAGER','PATIENT_PORTAL_LINK_MANAGE'),
        ('MANAGER','APPOINTMENTS_MANAGE'), ('MANAGER','SCHEDULES_MANAGE'),
        ('MANAGER','QUEUE_MANAGE'), ('MANAGER','ENCOUNTERS_CREATE'),
        ('MANAGER','QUEUE_SESSION_MANAGE'),
        ('MANAGER','BILLING_MANAGE'), ('MANAGER','REPORTS_VIEW'),
        ('DOCTOR','PATIENTS_VIEW'), ('DOCTOR','APPOINTMENTS_MANAGE'),
        ('DOCTOR','ENCOUNTERS_CLINICAL'),
        ('DOCTOR','ENCOUNTERS_QUEUE_BYPASS'),
        ('DOCTOR','ENCOUNTERS_SIGN'), ('DOCTOR','ENCOUNTERS_AMEND'),
        ('DOCTOR','PRESCRIPTIONS_WRITE'),('DOCTOR','PRESCRIPTIONS_ALLERGY_OVERRIDE'),
        ('NURSE','PATIENTS_VIEW'), ('NURSE','QUEUE_MANAGE'),
        ('NURSE','ENCOUNTERS_CREATE'), ('NURSE','ENCOUNTERS_CLINICAL'),
        ('RECEPTIONIST','PATIENTS_MANAGE'), ('RECEPTIONIST','PATIENTS_VIEW'),
        ('RECEPTIONIST','PATIENT_PORTAL_LINK_MANAGE'),
        ('RECEPTIONIST','APPOINTMENTS_MANAGE'), ('RECEPTIONIST','QUEUE_MANAGE'),
        ('RECEPTIONIST','ENCOUNTERS_CREATE'),
        ('PHARMACIST','PATIENTS_VIEW'), ('PHARMACIST','PHARMACY_DISPENSE'),
        ('PHARMACIST','PHARMACY_ALLERGY_OVERRIDE'),
        ('PHARMACIST','INVENTORY_MANAGE'), ('PHARMACIST','REPORTS_VIEW'),
        ('CASHIER','PATIENTS_VIEW'), ('CASHIER','BILLING_MANAGE'),
        ('CASHIER','PAYMENT_COLLECT'), ('CASHIER','PAYMENT_REFUND'), ('CASHIER','REPORTS_VIEW'),
        ('LAB_TECH','PATIENTS_VIEW'), ('LAB_TECH','ENCOUNTERS_CLINICAL'),
        ('PATIENT','APPOINTMENTS_SELF')
    ) v(role_code, permission_code)
)
INSERT dbo.role_permissions (role_id, permission_id)
SELECT r.role_id, p.permission_id
FROM role_permission_seed s
JOIN dbo.roles r ON r.role_code = s.role_code
JOIN dbo.permissions p ON p.permission_code = s.permission_code
WHERE NOT EXISTS
    (SELECT 1 FROM dbo.role_permissions rp
     WHERE rp.role_id = r.role_id AND rp.permission_id = p.permission_id);

-- Calling the branch-wide queue belongs to reception staff, not to a doctor-only account.
DELETE rp FROM dbo.role_permissions rp
JOIN dbo.roles r ON r.role_id = rp.role_id AND r.role_code = 'DOCTOR'
JOIN dbo.permissions p ON p.permission_id = rp.permission_id AND p.permission_code = 'QUEUE_MANAGE';
GO

/*=============================================================================
  11. VIEW VẬN HÀNH VÀ ĐỐI SOÁT
=============================================================================*/

-- Gán chi nhánh cho hồ sơ trước Slice 08 khi có bằng chứng từ giao dịch/link.
-- Hồ sơ chưa suy ra được chi nhánh vẫn NULL và không xuất hiện trong API chi nhánh.
UPDATE p SET registration_branch_id=COALESCE(
    (SELECT TOP (1) a.branch_id FROM dbo.appointments a WHERE a.patient_id=p.patient_id ORDER BY a.created_at_utc),
    (SELECT TOP (1) e.branch_id FROM dbo.encounters e WHERE e.patient_id=p.patient_id ORDER BY e.created_at_utc),
    (SELECT TOP (1) l.verified_branch_id FROM dbo.user_patient_access l WHERE l.patient_id=p.patient_id AND l.verified_branch_id IS NOT NULL ORDER BY l.created_at_utc),
    (SELECT e.primary_branch_id FROM dbo.employees e WHERE e.user_id=p.created_by_user_id)
) FROM dbo.patients p WHERE p.registration_branch_id IS NULL;
GO

CREATE OR ALTER VIEW dbo.v_auth_patient_reference_v1
AS
SELECT
    patient_id,
    public_id,
    patient_code,
    full_name,
    date_of_birth,
    status
FROM dbo.patients;
GO

CREATE OR ALTER VIEW dbo.v_available_appointment_slots
AS
SELECT
    s.public_id AS slot_public_id,
    b.public_id AS branch_public_id,
    b.branch_code,
    b.branch_name,
    b.timezone_name,
    d.public_id AS doctor_public_id,
    e.full_name AS doctor_name,
    s.room_id,
    r.public_id AS room_public_id,
    r.room_code,
    r.room_name,
    svc.public_id AS service_public_id,
    svc.service_code,
    svc.service_name,
    CONVERT(varchar(30),bp.price_amount) AS price_amount,
    bp.currency_code,
    s.service_date_local,
    s.start_time_local,
    s.end_time_local,
    s.starts_at_utc,
    s.ends_at_utc,
    s.booking_opens_at_utc,
    s.booking_closes_at_utc
FROM dbo.appointment_slots s
JOIN dbo.branches b ON b.branch_id = s.branch_id AND b.is_active = 1
JOIN dbo.doctors d ON d.doctor_id = s.doctor_id AND d.is_active = 1
JOIN dbo.employees e ON e.employee_id = d.employee_id AND e.is_active = 1 AND e.employment_status='ACTIVE'
JOIN dbo.doctor_branch_assignments dba ON dba.doctor_id=d.doctor_id AND dba.branch_id=s.branch_id
 AND dba.is_active=1 AND dba.effective_from<=s.service_date_local
 AND (dba.effective_to IS NULL OR dba.effective_to>=s.service_date_local)
JOIN dbo.rooms r ON r.room_id = s.room_id AND r.is_active = 1
JOIN dbo.doctor_services ds ON ds.doctor_id=d.doctor_id AND ds.is_active=1
JOIN dbo.services svc ON svc.service_id=ds.service_id AND svc.is_active=1
JOIN dbo.service_branch_prices bp ON bp.branch_id=s.branch_id AND bp.service_id=svc.service_id
 AND bp.is_available=1 AND bp.effective_from<=s.service_date_local
 AND (bp.effective_to IS NULL OR bp.effective_to>=s.service_date_local)
WHERE s.status = 'OPEN'
  AND (svc.service_type NOT IN ('CONSULTATION','LAB','IMAGING','PROCEDURE','VACCINATION')
       OR r.room_type = CASE WHEN svc.service_type='VACCINATION' THEN 'PROCEDURE' ELSE svc.service_type END)
  AND d.accepts_online_booking = 1
  AND s.walk_in_encounter_id IS NULL
  AND COALESCE(ds.custom_duration_min,svc.default_duration_min) <= DATEDIFF(MINUTE,s.starts_at_utc,s.ends_at_utc)
  AND SYSUTCDATETIME() >= s.booking_opens_at_utc
  AND SYSUTCDATETIME() < s.booking_closes_at_utc
  AND NOT EXISTS
      (SELECT 1 FROM dbo.appointments a
       WHERE a.slot_id = s.slot_id AND a.occupies_slot = 1);
GO

CREATE OR ALTER VIEW dbo.v_patient_identity_members
AS
SELECT patient_id,CASE WHEN status='MERGED' THEN merged_into_patient_id ELSE patient_id END AS canonical_patient_id
FROM dbo.patients;
GO

CREATE OR ALTER VIEW dbo.v_doctor_daily_schedule
AS
SELECT
    s.branch_id,
    s.service_date_local,
    s.doctor_id,
    e.full_name AS doctor_name,
    s.slot_id,
    s.start_time_local,
    s.end_time_local,
    s.status AS slot_status,
    a.appointment_id,
    a.appointment_code,
    a.patient_id,
    p.patient_code,
    p.full_name AS patient_name,
    a.status AS appointment_status,
    a.booking_channel
FROM dbo.appointment_slots s
JOIN dbo.doctors d ON d.doctor_id = s.doctor_id
JOIN dbo.employees e ON e.employee_id = d.employee_id
LEFT JOIN dbo.appointments a ON a.slot_id = s.slot_id AND a.occupies_slot = 1
LEFT JOIN dbo.patients p ON p.patient_id = a.patient_id;
GO

CREATE OR ALTER VIEW dbo.v_current_queue
AS
SELECT
    b.public_id AS branch_public_id,
    qs.queue_date_local,
    qs.queue_type,
    qt.public_id AS queue_ticket_public_id,
    qt.display_number,
    qt.priority_level,
    qt.status,
    qt.issued_at_utc,
    qt.called_at_utc,
    qt.service_started_at_utc,
    en.public_id AS encounter_public_id,
    en.encounter_code,
    p.public_id AS patient_public_id,
    p.patient_code,
    p.full_name AS patient_name,
    d.public_id AS doctor_public_id,
    emp.full_name AS doctor_name,
    r.public_id AS room_public_id,
    r.room_name
FROM dbo.queue_tickets qt
JOIN dbo.queue_sessions qs ON qs.queue_session_id = qt.queue_session_id
JOIN dbo.branches b ON b.branch_id = qs.branch_id
JOIN dbo.encounters en ON en.encounter_id = qt.encounter_id
JOIN dbo.patients p ON p.patient_id = en.patient_id
JOIN dbo.doctors d ON d.doctor_id = en.attending_doctor_id
JOIN dbo.employees emp ON emp.employee_id = d.employee_id
LEFT JOIN dbo.rooms r ON r.room_id = en.room_id
WHERE qs.status = 'OPEN' AND qt.status IN ('WAITING','CALLED','SERVING','SKIPPED');
GO

CREATE OR ALTER VIEW dbo.v_patient_encounter_history
AS
SELECT
    en.patient_id,
    p.patient_code,
    en.encounter_id,
    en.encounter_code,
    en.branch_id,
    b.branch_name,
    en.arrived_at_utc,
    en.started_at_utc,
    en.completed_at_utc,
    en.signed_at_utc,
    en.status,
    en.encounter_source,
    en.attending_doctor_id,
    emp.full_name AS doctor_name,
    en.chief_complaint,
    en.clinical_assessment,
    en.treatment_plan
FROM dbo.encounters en
JOIN dbo.patients p ON p.patient_id = en.patient_id
JOIN dbo.branches b ON b.branch_id = en.branch_id
JOIN dbo.doctors d ON d.doctor_id = en.attending_doctor_id
JOIN dbo.employees emp ON emp.employee_id = d.employee_id;
GO

CREATE OR ALTER VIEW dbo.v_prescription_remaining
AS
SELECT
    p.prescription_id,
    p.prescription_code,
    p.status AS prescription_status,
    pi.prescription_item_id,
    pi.medicine_id,
    pi.medicine_name_snapshot,
    pi.prescribed_quantity,
    pi.dispensed_quantity,
    CONVERT(decimal(18,3), pi.prescribed_quantity - pi.dispensed_quantity) AS remaining_quantity
FROM dbo.prescriptions p
JOIN dbo.prescription_items pi ON pi.prescription_id = p.prescription_id;
GO

CREATE OR ALTER VIEW dbo.v_inventory_by_batch
AS
SELECT
    l.branch_id,
    l.inventory_location_id,
    l.location_code,
    b.medicine_batch_id,
    b.batch_number,
    b.expiry_date,
    b.status AS batch_status,
    m.medicine_id,
    m.medicine_code,
    m.generic_name,
    ib.quantity_on_hand,
    ib.quantity_reserved,
    ib.available_quantity,
    ib.last_movement_at_utc
FROM dbo.inventory_balances ib
JOIN dbo.inventory_locations l ON l.inventory_location_id = ib.inventory_location_id
JOIN dbo.medicine_batches b ON b.medicine_batch_id = ib.medicine_batch_id
JOIN dbo.medicines m ON m.medicine_id = b.medicine_id;
GO

CREATE OR ALTER VIEW dbo.v_low_stock
AS
SELECT
    l.branch_id,
    mb.medicine_id,
    m.medicine_code,
    m.generic_name,
    SUM(ib.available_quantity) AS available_quantity,
    m.reorder_level
FROM dbo.inventory_balances ib
JOIN dbo.inventory_locations l ON l.inventory_location_id = ib.inventory_location_id
JOIN dbo.medicine_batches mb ON mb.medicine_batch_id = ib.medicine_batch_id
JOIN dbo.medicines m ON m.medicine_id = mb.medicine_id
WHERE l.location_type <> 'QUARANTINE'
GROUP BY l.branch_id, mb.medicine_id, m.medicine_code, m.generic_name, m.reorder_level
HAVING SUM(ib.available_quantity) <= m.reorder_level;
GO

CREATE OR ALTER VIEW dbo.v_expiring_medicine_batches
AS
SELECT
    l.branch_id,
    ib.inventory_location_id,
    mb.medicine_batch_id,
    m.medicine_code,
    m.generic_name,
    mb.batch_number,
    mb.expiry_date,
    ib.available_quantity,
    DATEDIFF(DAY, CAST(SYSUTCDATETIME() AS date), mb.expiry_date) AS days_to_expiry
FROM dbo.inventory_balances ib
JOIN dbo.inventory_locations l ON l.inventory_location_id = ib.inventory_location_id
JOIN dbo.medicine_batches mb ON mb.medicine_batch_id = ib.medicine_batch_id
JOIN dbo.medicines m ON m.medicine_id = mb.medicine_id
WHERE ib.quantity_on_hand > 0
  AND mb.expiry_date <= DATEADD(DAY, 90, CAST(SYSUTCDATETIME() AS date));
GO

CREATE OR ALTER VIEW dbo.v_inventory_reconciliation
AS
SELECT
    ib.inventory_location_id,
    ib.medicine_batch_id,
    ib.quantity_on_hand AS balance_quantity,
    COALESCE(SUM(im.quantity_delta), 0) AS ledger_quantity,
    CONVERT(decimal(18,3), ib.quantity_on_hand - COALESCE(SUM(im.quantity_delta), 0)) AS difference
FROM dbo.inventory_balances ib
LEFT JOIN dbo.inventory_movements im
  ON im.inventory_location_id = ib.inventory_location_id
 AND im.medicine_batch_id = ib.medicine_batch_id
GROUP BY ib.inventory_location_id, ib.medicine_batch_id, ib.quantity_on_hand;
GO

CREATE OR ALTER VIEW dbo.v_invoice_balances
AS
SELECT
    i.invoice_id,
    i.invoice_number,
    i.encounter_id,
    i.patient_id,
    i.branch_id,
    i.status,
    i.patient_payable_amount,
    CONVERT(decimal(19,2), COALESCE(pa.paid_amount, 0)) AS paid_amount,
    CONVERT(decimal(19,2), COALESCE(ra.refunded_amount, 0)) AS refunded_amount,
    CONVERT(decimal(19,2), i.patient_payable_amount - COALESCE(pa.paid_amount, 0)
                              + COALESCE(ra.refunded_amount, 0)) AS balance_due
FROM dbo.invoices i
OUTER APPLY
(
    SELECT SUM(x.allocated_amount) AS paid_amount
    FROM dbo.payment_allocations x
    JOIN dbo.payments p ON p.payment_id = x.payment_id AND p.status = 'SUCCEEDED'
    WHERE x.invoice_id = i.invoice_id
) pa
OUTER APPLY
(
    SELECT SUM(x.refunded_amount) AS refunded_amount
    FROM dbo.refund_allocations x
    JOIN dbo.payment_refunds pr ON pr.payment_refund_id = x.payment_refund_id
                                AND pr.status = 'SUCCEEDED'
    JOIN dbo.payment_allocations alloc ON alloc.payment_allocation_id = x.payment_allocation_id
    WHERE alloc.invoice_id = i.invoice_id
) ra;
GO

CREATE OR ALTER VIEW dbo.v_daily_cash_collection
AS
WITH cash_events AS
(
    SELECT
        p.branch_id,
        CAST((p.paid_at_utc AT TIME ZONE 'UTC' AT TIME ZONE b.timezone_name) AS date) AS business_date,
        p.payment_method,
        p.amount AS amount
    FROM dbo.payments p
    JOIN dbo.branches b ON b.branch_id = p.branch_id
    WHERE p.status = 'SUCCEEDED'
    UNION ALL
    SELECT
        p.branch_id,
        CAST((r.refunded_at_utc AT TIME ZONE 'UTC' AT TIME ZONE b.timezone_name) AS date),
        r.refund_method,
        -r.amount
    FROM dbo.payment_refunds r
    JOIN dbo.payments p ON p.payment_id = r.payment_id
    JOIN dbo.branches b ON b.branch_id = p.branch_id
    WHERE r.status = 'SUCCEEDED'
)
SELECT branch_id, business_date, payment_method, SUM(amount) AS net_collected_amount
FROM cash_events
GROUP BY branch_id, business_date, payment_method;
GO

CREATE OR ALTER VIEW dbo.v_doctor_time_off_conflicts
AS
SELECT
    dto.doctor_time_off_id,
    dto.doctor_id,
    dto.branch_id AS time_off_branch_id,
    a.appointment_id,
    a.appointment_code,
    a.branch_id AS appointment_branch_id,
    a.scheduled_start_utc,
    a.scheduled_end_utc,
    a.status
FROM dbo.doctor_time_off dto
JOIN dbo.appointments a
  ON a.doctor_id = dto.doctor_id
 AND (dto.branch_id IS NULL OR dto.branch_id = a.branch_id)
 AND a.occupies_slot = 1
 AND a.scheduled_start_utc < dto.ends_at_utc
 AND a.scheduled_end_utc > dto.starts_at_utc
WHERE dto.status = 'APPROVED';
GO

CREATE OR ALTER VIEW dbo.v_clinic_principal_v1
AS
SELECT
    u.user_id,
    u.public_id AS user_public_id,
    u.token_version,
    r.role_code,
    ur.branch_id AS role_branch_id,
    p.permission_code
FROM dbo.users u
JOIN dbo.user_roles ur ON ur.user_id = u.user_id
JOIN dbo.roles r ON r.role_id = ur.role_id AND r.is_active = 1
LEFT JOIN dbo.role_permissions rp ON rp.role_id = r.role_id
LEFT JOIN dbo.permissions p ON p.permission_id = rp.permission_id
WHERE u.status = 'ACTIVE'
  AND u.deleted_at_utc IS NULL
  AND (u.locked_until_utc IS NULL OR u.locked_until_utc <= SYSUTCDATETIME())
  AND ur.is_active = 1
  AND ur.valid_from_utc <= SYSUTCDATETIME()
  AND (ur.valid_to_utc IS NULL OR ur.valid_to_utc > SYSUTCDATETIME());
GO

CREATE OR ALTER VIEW dbo.v_public_branches_v1
AS
SELECT
    public_id, branch_code, branch_name, phone, email, address_line, ward,
    district, province, timezone_name, booking_horizon_days,
    online_hold_minutes, cancellation_deadline_minutes
FROM dbo.branches
WHERE is_active = 1;
GO

CREATE OR ALTER VIEW dbo.v_public_specialties_v1
AS
SELECT public_id, specialty_code, specialty_name, description
FROM dbo.specialties
WHERE is_active = 1;
GO

CREATE OR ALTER VIEW dbo.v_public_services_v1
AS
SELECT
    b.public_id AS branch_public_id,
    s.public_id AS service_public_id,
    s.service_code,
    s.service_name,
    s.service_type,
    s.default_duration_min,
    s.requires_doctor,
    sc.public_id AS category_public_id,
    sc.category_code,
    sc.category_name,
    sp.public_id AS specialty_public_id,
    sp.specialty_code,
    sp.specialty_name,
    CONVERT(varchar(30), bp.price_amount) AS price_amount,
    bp.currency_code,
    bp.effective_from
FROM dbo.branches b
CROSS APPLY
(
    SELECT CONVERT(date, (SYSUTCDATETIME() AT TIME ZONE 'UTC') AT TIME ZONE b.timezone_name) AS local_date
) clock
JOIN dbo.service_branch_prices bp
  ON bp.branch_id = b.branch_id
 AND bp.is_available = 1
 AND bp.effective_from <= clock.local_date
 AND (bp.effective_to IS NULL OR bp.effective_to >= clock.local_date)
JOIN dbo.services s ON s.service_id = bp.service_id AND s.is_active = 1
JOIN dbo.service_categories sc ON sc.service_category_id = s.service_category_id AND sc.is_active = 1
LEFT JOIN dbo.specialties sp ON sp.specialty_id = s.specialty_id AND sp.is_active = 1
WHERE b.is_active = 1;
GO

CREATE OR ALTER VIEW dbo.v_public_doctors_v1
AS
SELECT
    d.public_id AS doctor_public_id,
    e.full_name,
    d.academic_title,
    d.biography,
    d.default_slot_minutes,
    b.public_id AS branch_public_id,
    b.branch_name,
    sp.public_id AS specialty_public_id,
    sp.specialty_name,
    svc.public_id AS service_public_id
FROM dbo.doctors d
JOIN dbo.employees e ON e.employee_id = d.employee_id AND e.employment_status = 'ACTIVE'
JOIN dbo.users u ON u.user_id = e.user_id AND u.status = 'ACTIVE' AND u.deleted_at_utc IS NULL
JOIN dbo.doctor_branch_assignments dba
  ON dba.doctor_id = d.doctor_id
 AND dba.is_active = 1
JOIN dbo.branches b
  ON b.branch_id = dba.branch_id
 AND b.is_active = 1
 AND dba.effective_from <= CONVERT(date, (SYSUTCDATETIME() AT TIME ZONE 'UTC') AT TIME ZONE b.timezone_name)
 AND (dba.effective_to IS NULL OR dba.effective_to >= CONVERT(date, (SYSUTCDATETIME() AT TIME ZONE 'UTC') AT TIME ZONE b.timezone_name))
LEFT JOIN dbo.doctor_specialties ds ON ds.doctor_id = d.doctor_id
LEFT JOIN dbo.specialties sp ON sp.specialty_id = ds.specialty_id AND sp.is_active = 1
LEFT JOIN dbo.doctor_services dsvc ON dsvc.doctor_id = d.doctor_id AND dsvc.is_active = 1
LEFT JOIN dbo.services svc
  ON svc.service_id = dsvc.service_id
 AND svc.is_active = 1
 AND EXISTS
     (SELECT 1 FROM dbo.v_public_services_v1 ps
      WHERE ps.branch_public_id=b.public_id AND ps.service_public_id=svc.public_id)
WHERE d.is_active = 1 AND d.accepts_online_booking = 1 AND svc.public_id IS NOT NULL;
GO

CREATE OR ALTER VIEW dbo.v_catalog_branches_v1
AS
SELECT branch_id,public_id,branch_code,branch_name,medical_license_no,phone,email,
       address_line,ward,district,province,timezone_name,booking_horizon_days,
       online_hold_minutes,cancellation_deadline_minutes,check_in_early_minutes,
       check_in_late_minutes,walk_in_max_wait_minutes,is_active,CONVERT(varbinary(8),row_ver) AS row_version
FROM dbo.branches;
GO

CREATE OR ALTER VIEW dbo.v_catalog_categories_v1
AS
SELECT service_category_id,public_id,category_code,category_name,display_order,is_active,
       CONVERT(varbinary(8),row_ver) AS row_version
FROM dbo.service_categories;
GO

CREATE OR ALTER VIEW dbo.v_catalog_specialties_v1
AS
SELECT specialty_id,public_id,specialty_code,specialty_name,description,is_active,
       CONVERT(varbinary(8),row_ver) AS row_version
FROM dbo.specialties;
GO

CREATE OR ALTER VIEW dbo.v_catalog_rooms_v1
AS
SELECT
    r.room_id, r.public_id, r.branch_id, b.public_id AS branch_public_id,
    b.branch_code, b.branch_name, r.room_code, r.room_name, r.room_type,
    r.floor_no, r.capacity, r.is_active,
    CONVERT(varbinary(8), r.row_ver) AS row_version
FROM dbo.rooms r
JOIN dbo.branches b ON b.branch_id = r.branch_id;
GO

CREATE OR ALTER VIEW dbo.v_catalog_services_v1
AS
SELECT
    s.service_id, s.public_id, s.service_code, s.service_name, s.service_type,
    s.default_duration_min, s.current_price, s.requires_doctor, s.result_schema_json, s.is_active,
    CONVERT(varbinary(8), s.row_ver) AS row_version,
    sc.service_category_id, sc.public_id AS category_public_id,
    sc.category_code, sc.category_name,
    sp.specialty_id, sp.public_id AS specialty_public_id,
    sp.specialty_code, sp.specialty_name,
    bp.branch_id, b.public_id AS branch_public_id,
    bp.public_id AS price_public_id,
    CONVERT(varchar(30), bp.price_amount) AS price_amount,
    bp.currency_code, bp.effective_from, bp.effective_to, bp.is_available
FROM dbo.services s
JOIN dbo.service_categories sc ON sc.service_category_id = s.service_category_id
LEFT JOIN dbo.specialties sp ON sp.specialty_id = s.specialty_id
LEFT JOIN dbo.service_branch_prices bp ON bp.service_id = s.service_id
LEFT JOIN dbo.branches b ON b.branch_id = bp.branch_id;
GO

/*=============================================================================
  12. HELPER PROCEDURES: ACTOR, RBAC, SỐ CHỨNG TỪ, AUDIT
=============================================================================*/

CREATE OR ALTER PROCEDURE dbo.sp_assert_actor
    @actor_user_id bigint
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @context_actor bigint = TRY_CONVERT(bigint, SESSION_CONTEXT(N'actor_user_id'));
    IF @context_actor IS NULL OR @context_actor <> @actor_user_id
        THROW 51000, N'Danh tính phiên làm việc không khớp actor_user_id.', 1;

    IF NOT EXISTS
    (
        SELECT 1 FROM dbo.users
        WHERE user_id = @actor_user_id
          AND status = 'ACTIVE'
          AND deleted_at_utc IS NULL
          AND (locked_until_utc IS NULL OR locked_until_utc <= SYSUTCDATETIME())
    )
        THROW 51001, N'Tài khoản không hoạt động hoặc đang bị khóa.', 1;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_assert_permission
    @actor_user_id bigint,
    @permission_code varchar(80),
    @branch_id bigint = NULL
AS
BEGIN
    SET NOCOUNT ON;
    EXEC dbo.sp_assert_actor @actor_user_id = @actor_user_id;

    IF NOT EXISTS
    (
        SELECT 1
        FROM dbo.user_roles ur
        JOIN dbo.roles r ON r.role_id = ur.role_id AND r.is_active = 1
        LEFT JOIN dbo.role_permissions rp ON rp.role_id = r.role_id
        LEFT JOIN dbo.permissions p ON p.permission_id = rp.permission_id
        WHERE ur.user_id = @actor_user_id
          AND ur.is_active = 1
          AND ur.valid_from_utc <= SYSUTCDATETIME()
          AND (ur.valid_to_utc IS NULL OR ur.valid_to_utc > SYSUTCDATETIME())
          AND (ur.branch_id IS NULL OR ur.branch_id = @branch_id)
          AND (r.role_code = 'ADMIN' OR p.permission_code = @permission_code)
    )
        THROW 51002, N'Người dùng không có quyền thực hiện thao tác trong phạm vi này.', 1;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_write_audit
    @actor_user_id bigint = NULL,
    @branch_id bigint = NULL,
    @action_code varchar(100),
    @entity_type varchar(50),
    @entity_id varchar(100),
    @old_values_json nvarchar(max) = NULL,
    @new_values_json nvarchar(max) = NULL
AS
BEGIN
    SET NOCOUNT ON;

    IF @old_values_json IS NOT NULL AND ISJSON(@old_values_json) <> 1
        THROW 51003, N'old_values_json không phải JSON hợp lệ.', 1;
    IF @new_values_json IS NOT NULL AND ISJSON(@new_values_json) <> 1
        THROW 51004, N'new_values_json không phải JSON hợp lệ.', 1;

    DECLARE @request_id uniqueidentifier = TRY_CONVERT(uniqueidentifier, SESSION_CONTEXT(N'request_id'));
    DECLARE @previous_hash binary(32);
    SELECT TOP (1) @previous_hash = record_hash
    FROM dbo.audit_logs WITH (UPDLOCK, HOLDLOCK)
    ORDER BY audit_log_id DESC;

    DECLARE @occurred_at_utc datetime2(3) = SYSUTCDATETIME();
    DECLARE @material nvarchar(max) = CONCAT(
        COALESCE(CONVERT(varchar(20), @actor_user_id), ''), '|',
        COALESCE(CONVERT(varchar(20), @branch_id), ''), '|', @action_code, '|',
        @entity_type, '|', @entity_id, '|', COALESCE(@old_values_json, ''), '|',
        COALESCE(@new_values_json, ''), '|', CONVERT(varchar(33), @occurred_at_utc, 126), '|',
        COALESCE(CONVERT(varchar(64), @previous_hash, 2), ''));
    DECLARE @record_hash binary(32) = HASHBYTES('SHA2_256', @material);

    INSERT dbo.audit_logs
        (actor_user_id, branch_id, action_code, entity_type, entity_id,
         old_values_json, new_values_json, request_id, occurred_at_utc,
         previous_hash, record_hash)
    VALUES
        (@actor_user_id, @branch_id, @action_code, @entity_type, @entity_id,
         @old_values_json, @new_values_json, @request_id, @occurred_at_utc,
         @previous_hash, @record_hash);
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_next_document_number
    @branch_id bigint,
    @document_type varchar(20),
    @sequence_date date,
    @prefix varchar(10),
    @document_number varchar(40) OUTPUT
AS
BEGIN
    SET NOCOUNT ON;

    IF @@TRANCOUNT = 0
        THROW 51005, N'sp_next_document_number phải chạy trong transaction của nghiệp vụ.', 1;

    DECLARE @lock_result int;
    DECLARE @resource nvarchar(255) = CONCAT(N'doc-seq:', @branch_id, N':', @document_type, N':', CONVERT(char(8), @sequence_date, 112));
    EXEC @lock_result = sys.sp_getapplock
        @Resource = @resource,
        @LockMode = 'Exclusive',
        @LockOwner = 'Transaction',
        @LockTimeout = 10000;
    IF @lock_result < 0
        THROW 51006, N'Không thể khóa bộ đếm số chứng từ.', 1;

    DECLARE @next_value int;
    UPDATE dbo.document_sequences WITH (UPDLOCK, HOLDLOCK)
       SET current_value = current_value + 1,
           updated_at_utc = SYSUTCDATETIME(),
           @next_value = current_value + 1
     WHERE branch_id = @branch_id
       AND document_type = @document_type
       AND sequence_date = @sequence_date;

    IF @@ROWCOUNT = 0
    BEGIN
        SET @next_value = 1;
        INSERT dbo.document_sequences
            (branch_id, document_type, sequence_date, current_value)
        VALUES (@branch_id, @document_type, @sequence_date, @next_value);
    END;

    DECLARE @candidate_number varchar(100)=CONCAT(@prefix,'-',CONVERT(char(8),@sequence_date,112),'-',
        RIGHT(REPLICATE('0',6)+CONVERT(varchar(10),@next_value),6),'-',CONVERT(varchar(20),@branch_id));
    IF LEN(@candidate_number)>40 THROW 51007,N'Mã chứng từ vượt quá 40 ký tự.',1;
    SET @document_number=@candidate_number;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_get_branch_business_date
    @branch_id bigint,
    @utc_time datetime2(3) = NULL,
    @business_date date OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    IF @utc_time IS NULL SET @utc_time = SYSUTCDATETIME();

    DECLARE @timezone_name sysname;
    SELECT @timezone_name = timezone_name FROM dbo.branches WHERE branch_id = @branch_id;
    IF @timezone_name IS NULL OR NOT EXISTS
        (SELECT 1 FROM sys.time_zone_info WHERE name = @timezone_name)
        THROW 51007, N'Múi giờ chi nhánh không hợp lệ trên SQL Server.', 1;

    SET @business_date = CAST((@utc_time AT TIME ZONE 'UTC' AT TIME ZONE @timezone_name) AS date);
END;
GO

/*=============================================================================
  13. TRIGGER PHÒNG VỆ THEO TẬP (KHÔNG VIẾT THEO TỪNG ROW)
=============================================================================*/

CREATE OR ALTER TRIGGER dbo.trg_branches_timezone_guard
ON dbo.branches
AFTER INSERT, UPDATE
AS
BEGIN
    SET NOCOUNT ON;

    IF EXISTS
    (
        SELECT 1 FROM inserted i
        WHERE NOT EXISTS (SELECT 1 FROM sys.time_zone_info z WHERE z.name = i.timezone_name)
    )
        THROW 52000, N'timezone_name không tồn tại trong sys.time_zone_info của SQL Server.', 1;

    IF EXISTS
    (
        SELECT 1
        FROM inserted i
        JOIN deleted d ON d.branch_id = i.branch_id
        WHERE i.timezone_name <> d.timezone_name
          AND EXISTS (SELECT 1 FROM dbo.appointment_slots s WHERE s.branch_id = i.branch_id)
    )
        THROW 52001, N'Không được đổi múi giờ khi chi nhánh đã có slot lịch.', 1;
END;
GO

CREATE OR ALTER TRIGGER dbo.trg_working_schedules_guard
ON dbo.doctor_working_schedules
AFTER INSERT, UPDATE
AS
BEGIN
    SET NOCOUNT ON;

    IF EXISTS
    (
        SELECT 1
        FROM inserted i
        JOIN dbo.rooms r ON r.room_id = i.room_id
        WHERE r.branch_id <> i.branch_id OR r.is_active = 0
    )
        THROW 52002, N'Phòng khám không hoạt động hoặc không thuộc chi nhánh của ca làm.', 1;

    IF EXISTS
    (
        SELECT 1
        FROM inserted i
        WHERE i.is_active = 1
          AND NOT EXISTS
          (
              SELECT 1
              FROM dbo.doctor_branch_assignments a
              WHERE a.doctor_id = i.doctor_id
                AND a.branch_id = i.branch_id
                AND a.is_active = 1
                AND a.effective_from <= i.effective_from
                AND (a.effective_to IS NULL OR a.effective_to >= COALESCE(i.effective_to, i.effective_from))
          )
    )
        THROW 52003, N'Bác sĩ chưa được phân công hợp lệ tại chi nhánh cho toàn bộ hiệu lực ca làm.', 1;

    IF EXISTS
    (
        SELECT 1
        FROM inserted i
        JOIN dbo.doctor_working_schedules x
          ON x.working_schedule_id <> i.working_schedule_id
         AND x.is_active = 1 AND i.is_active = 1
         AND x.weekday_iso = i.weekday_iso
         AND x.local_start_time < i.local_end_time
         AND x.local_end_time > i.local_start_time
         AND x.effective_from <= COALESCE(i.effective_to, CONVERT(date,'99991231'))
         AND i.effective_from <= COALESCE(x.effective_to, CONVERT(date,'99991231'))
         AND x.doctor_id = i.doctor_id
    )
        THROW 52004, N'Ca làm bị chồng lấn theo bác sĩ.', 1;

    IF EXISTS
    (
        SELECT 1 FROM inserted i JOIN dbo.rooms r ON r.room_id=i.room_id
        WHERE i.is_active=1 AND r.capacity<
            (SELECT COUNT(*) FROM dbo.doctor_working_schedules x
             WHERE x.is_active=1 AND x.room_id=i.room_id AND x.weekday_iso=i.weekday_iso
               AND x.local_start_time<i.local_end_time AND x.local_end_time>i.local_start_time
               AND x.effective_from<=COALESCE(i.effective_to,CONVERT(date,'99991231'))
               AND i.effective_from<=COALESCE(x.effective_to,CONVERT(date,'99991231')))
    ) THROW 52004,N'Ca làm vượt sức chứa của phòng.',1;

    IF EXISTS
    (
        SELECT 1
        FROM inserted i
        JOIN deleted d ON d.working_schedule_id = i.working_schedule_id
        WHERE EXISTS (SELECT 1 FROM dbo.appointment_slots s WHERE s.working_schedule_id = i.working_schedule_id)
          AND (i.doctor_id <> d.doctor_id OR i.branch_id <> d.branch_id OR i.room_id <> d.room_id
               OR i.weekday_iso <> d.weekday_iso OR i.local_start_time <> d.local_start_time
               OR i.local_end_time <> d.local_end_time OR i.slot_duration_min <> d.slot_duration_min
               OR i.effective_from <> d.effective_from
               OR COALESCE(i.effective_to, CONVERT(date,'99991231')) <> COALESCE(d.effective_to, CONVERT(date,'99991231')))
    )
        THROW 52005, N'Không được thay đổi cấu trúc ca làm sau khi đã sinh slot; hãy ngừng ca cũ và tạo ca mới.', 1;
END;
GO

CREATE OR ALTER TRIGGER dbo.trg_schedule_breaks_guard
ON dbo.doctor_schedule_breaks
AFTER INSERT, UPDATE
AS
BEGIN
    SET NOCOUNT ON;

    IF EXISTS
    (
        SELECT 1
        FROM inserted i
        JOIN dbo.doctor_working_schedules s ON s.working_schedule_id = i.working_schedule_id
        WHERE i.local_start_time < s.local_start_time OR i.local_end_time > s.local_end_time
    )
        THROW 52006, N'Khoảng nghỉ phải nằm trọn trong ca làm.', 1;

    IF EXISTS
    (
        SELECT 1
        FROM inserted i
        JOIN dbo.doctor_schedule_breaks x
          ON x.working_schedule_id = i.working_schedule_id
         AND x.schedule_break_id <> i.schedule_break_id
         AND x.local_start_time < i.local_end_time
         AND x.local_end_time > i.local_start_time
    )
        THROW 52007, N'Các khoảng nghỉ trong cùng ca không được chồng lấn.', 1;

    IF EXISTS
    (
        SELECT 1
        FROM inserted i
        JOIN deleted d ON d.schedule_break_id = i.schedule_break_id
        WHERE EXISTS (SELECT 1 FROM dbo.appointment_slots s WHERE s.working_schedule_id = i.working_schedule_id)
          AND (i.working_schedule_id <> d.working_schedule_id
               OR i.local_start_time <> d.local_start_time OR i.local_end_time <> d.local_end_time)
    )
        THROW 52008, N'Không được đổi khoảng nghỉ sau khi đã sinh slot.', 1;
END;
GO

CREATE OR ALTER TRIGGER dbo.trg_time_off_guard
ON dbo.doctor_time_off
AFTER INSERT, UPDATE
AS
BEGIN
    SET NOCOUNT ON;

    IF EXISTS
    (
        SELECT 1
        FROM inserted i
        JOIN dbo.appointments a
          ON a.doctor_id = i.doctor_id
         AND (i.branch_id IS NULL OR a.branch_id = i.branch_id)
         AND a.occupies_slot = 1
         AND a.scheduled_start_utc < i.ends_at_utc
         AND a.scheduled_end_utc > i.starts_at_utc
        WHERE i.status = 'APPROVED'
    )
        THROW 52009, N'Không thể duyệt nghỉ vì đang có lịch hẹn hoạt động bị xung đột.', 1;
    IF EXISTS
    (
        SELECT 1 FROM inserted i JOIN dbo.appointment_slots s
          ON s.doctor_id=i.doctor_id AND (i.branch_id IS NULL OR s.branch_id=i.branch_id)
         AND s.starts_at_utc<i.ends_at_utc AND s.ends_at_utc>i.starts_at_utc
        WHERE i.status='APPROVED' AND s.walk_in_encounter_id IS NOT NULL
    ) THROW 52009,N'Không thể duyệt nghỉ vì đang có lượt walk-in hoạt động.',1;

    UPDATE s
       SET status = 'BLOCKED',
           blocked_reason = N'Bác sĩ nghỉ đã được duyệt',
           updated_at_utc = SYSUTCDATETIME()
    FROM dbo.appointment_slots s
    JOIN inserted i
      ON i.doctor_id = s.doctor_id
     AND (i.branch_id IS NULL OR i.branch_id = s.branch_id)
     AND i.status = 'APPROVED'
     AND s.starts_at_utc < i.ends_at_utc
     AND s.ends_at_utc > i.starts_at_utc
    WHERE s.status = 'OPEN';
END;
GO

CREATE OR ALTER TRIGGER dbo.trg_holidays_guard
ON dbo.clinic_holidays
AFTER INSERT, UPDATE
AS
BEGIN
    SET NOCOUNT ON;

    IF EXISTS
    (
        SELECT 1
        FROM inserted h
        JOIN dbo.appointment_slots s
          ON s.branch_id = h.branch_id AND s.service_date_local = h.holiday_date
         AND (h.is_closed_all_day = 1
              OR (s.start_time_local < h.local_end_time AND s.end_time_local > h.local_start_time))
        JOIN dbo.appointments a ON a.slot_id = s.slot_id AND a.occupies_slot = 1
    )
        THROW 52010, N'Không thể tạo giờ nghỉ lễ vì đang có lịch hẹn hoạt động.', 1;
    IF EXISTS
    (
        SELECT 1 FROM inserted h JOIN dbo.appointment_slots s
          ON s.branch_id=h.branch_id AND s.service_date_local=h.holiday_date
         AND (h.is_closed_all_day=1 OR (s.start_time_local<h.local_end_time AND s.end_time_local>h.local_start_time))
        WHERE s.walk_in_encounter_id IS NOT NULL
    ) THROW 52010,N'Không thể tạo giờ nghỉ lễ vì đang có lượt walk-in hoạt động.',1;

    UPDATE s
       SET status = 'BLOCKED',
           blocked_reason = h.holiday_name,
           updated_at_utc = SYSUTCDATETIME()
    FROM dbo.appointment_slots s
    JOIN inserted h
      ON h.branch_id = s.branch_id AND h.holiday_date = s.service_date_local
     AND (h.is_closed_all_day = 1
          OR (s.start_time_local < h.local_end_time AND s.end_time_local > h.local_start_time))
    WHERE s.status = 'OPEN';
END;
GO

CREATE OR ALTER TRIGGER dbo.trg_appointment_slots_guard
ON dbo.appointment_slots
AFTER INSERT, UPDATE
AS
BEGIN
    SET NOCOUNT ON;

    IF EXISTS
    (
        SELECT 1 FROM inserted i
        LEFT JOIN dbo.encounters e ON e.encounter_id=i.walk_in_encounter_id
        WHERE i.walk_in_encounter_id IS NOT NULL
          AND (i.status<>'OPEN' OR e.encounter_source<>'WALK_IN' OR e.status='CANCELLED'
               OR e.branch_id<>i.branch_id OR e.attending_doctor_id<>i.doctor_id OR e.room_id<>i.room_id
               OR EXISTS(SELECT 1 FROM dbo.appointments a WHERE a.slot_id=i.slot_id AND a.occupies_slot=1))
    ) THROW 52016,N'Slot walk-in không hợp lệ hoặc đã có lịch hẹn.',1;

    IF EXISTS
    (
        SELECT 1
        FROM inserted i
        JOIN dbo.doctor_working_schedules w ON w.working_schedule_id = i.working_schedule_id
        WHERE i.doctor_id <> w.doctor_id OR i.branch_id <> w.branch_id OR i.room_id <> w.room_id
           OR i.service_date_local < w.effective_from
           OR (w.effective_to IS NOT NULL AND i.service_date_local > w.effective_to)
           OR ((DATEDIFF(DAY, CONVERT(date,'19000101'), i.service_date_local) % 7) + 1) <> w.weekday_iso
           OR i.start_time_local < w.local_start_time OR i.end_time_local > w.local_end_time
    )
        THROW 52011, N'Slot không khớp ca làm, bác sĩ, chi nhánh, phòng hoặc thứ trong tuần.', 1;

    IF EXISTS
    (
        SELECT 1
        FROM inserted i
        JOIN dbo.appointment_slots x
          ON x.slot_id <> i.slot_id
         AND x.status <> 'CANCELLED' AND i.status <> 'CANCELLED'
         AND x.starts_at_utc < i.ends_at_utc AND x.ends_at_utc > i.starts_at_utc
         AND x.doctor_id = i.doctor_id
    )
        THROW 52012, N'Slot bị chồng lấn theo bác sĩ.', 1;

    IF EXISTS
    (
        SELECT 1 FROM inserted i JOIN dbo.rooms r ON r.room_id=i.room_id
        WHERE i.status<>'CANCELLED' AND r.capacity<
            (SELECT COUNT(*) FROM dbo.appointment_slots x
             WHERE x.status<>'CANCELLED' AND x.room_id=i.room_id
               AND x.starts_at_utc<i.ends_at_utc AND x.ends_at_utc>i.starts_at_utc)
    ) THROW 52012,N'Slot vượt sức chứa của phòng.',1;

    IF EXISTS
    (
        SELECT 1
        FROM inserted i
        JOIN dbo.doctor_schedule_breaks b ON b.working_schedule_id = i.working_schedule_id
        WHERE i.status = 'OPEN'
          AND b.local_start_time < i.end_time_local AND b.local_end_time > i.start_time_local
    )
        THROW 52013, N'Slot giao với khoảng nghỉ trong ca.', 1;

    IF EXISTS
    (
        SELECT 1
        FROM inserted i
        JOIN dbo.clinic_holidays h ON h.branch_id = i.branch_id AND h.holiday_date = i.service_date_local
        WHERE i.status = 'OPEN'
          AND (h.is_closed_all_day = 1
               OR (h.local_start_time < i.end_time_local AND h.local_end_time > i.start_time_local))
    )
        THROW 52014, N'Slot rơi vào thời gian chi nhánh nghỉ.', 1;

    IF EXISTS
    (
        SELECT 1
        FROM inserted i
        JOIN dbo.doctor_time_off t ON t.doctor_id = i.doctor_id
                                    AND (t.branch_id IS NULL OR t.branch_id = i.branch_id)
                                    AND t.status = 'APPROVED'
                                    AND t.starts_at_utc < i.ends_at_utc
                                    AND t.ends_at_utc > i.starts_at_utc
        WHERE i.status = 'OPEN'
    )
        THROW 52015, N'Slot rơi vào thời gian bác sĩ nghỉ.', 1;

    IF EXISTS
    (
        SELECT 1 FROM inserted i
        JOIN deleted d ON d.slot_id = i.slot_id
        WHERE EXISTS (SELECT 1 FROM dbo.appointments a WHERE a.slot_id = i.slot_id)
          AND (i.working_schedule_id <> d.working_schedule_id OR i.doctor_id <> d.doctor_id
               OR i.branch_id <> d.branch_id OR i.room_id <> d.room_id
               OR i.service_date_local <> d.service_date_local
               OR i.start_time_local <> d.start_time_local OR i.end_time_local <> d.end_time_local
               OR i.starts_at_utc <> d.starts_at_utc OR i.ends_at_utc <> d.ends_at_utc)
    )
        THROW 52016, N'Không được đổi thời gian/phạm vi slot đã từng có lịch hẹn.', 1;
END;
GO

CREATE OR ALTER TRIGGER dbo.trg_appointments_guard_and_history
ON dbo.appointments
AFTER INSERT, UPDATE
AS
BEGIN
    SET NOCOUNT ON;

    IF EXISTS
    (
        SELECT 1
        FROM inserted i
        JOIN dbo.appointment_slots s ON s.slot_id = i.slot_id
        WHERE i.branch_id <> s.branch_id OR i.doctor_id <> s.doctor_id
           OR i.scheduled_start_utc <> s.starts_at_utc OR i.scheduled_end_utc <> s.ends_at_utc
    )
        THROW 52017, N'Lịch hẹn không khớp slot/bác sĩ/chi nhánh/thời gian.', 1;

    IF EXISTS
    (
        SELECT 1
        FROM inserted i
        JOIN dbo.appointment_slots s ON s.slot_id = i.slot_id
        WHERE i.occupies_slot = 1 AND s.status IN ('BLOCKED','CANCELLED')
    )
        THROW 52018, N'Không thể giữ lịch trên slot đã khóa hoặc hủy.', 1;

    IF EXISTS
    (
        SELECT 1 FROM inserted i
        JOIN dbo.appointment_slots s ON s.slot_id=i.slot_id
        WHERE i.occupies_slot=1 AND s.walk_in_encounter_id IS NOT NULL
    )
        THROW 52018, N'Slot đã được giữ cho lượt đến trực tiếp.', 1;

    IF EXISTS
    (
        SELECT 1 FROM inserted i
        LEFT JOIN deleted prior ON prior.appointment_id=i.appointment_id
        JOIN dbo.appointment_slots s ON s.slot_id=i.slot_id
        JOIN dbo.services svc ON svc.service_id=i.service_id
        JOIN dbo.doctor_services ds ON ds.doctor_id=i.doctor_id AND ds.service_id=i.service_id
        WHERE i.occupies_slot=1
          AND (prior.appointment_id IS NULL OR prior.slot_id<>i.slot_id OR prior.service_id<>i.service_id)
          AND COALESCE(ds.custom_duration_min,svc.default_duration_min)>DATEDIFF(MINUTE,s.starts_at_utc,s.ends_at_utc)
    )
        THROW 52019, N'Thời lượng dịch vụ dài hơn slot.', 1;

    IF EXISTS
    (
        SELECT 1 FROM inserted i
        WHERE i.occupies_slot = 1
          AND NOT EXISTS
              (SELECT 1 FROM dbo.doctor_services ds
               WHERE ds.doctor_id = i.doctor_id AND ds.service_id = i.service_id AND ds.is_active = 1)
    )
        THROW 52019, N'Bác sĩ không được cấu hình thực hiện dịch vụ đã chọn.', 1;

    IF EXISTS
    (
        SELECT 1
        FROM inserted i
        JOIN dbo.appointments x
          ON x.appointment_id <> i.appointment_id
         AND x.patient_id = i.patient_id
         AND x.occupies_slot = 1 AND i.occupies_slot = 1
         AND x.scheduled_start_utc < i.scheduled_end_utc
         AND x.scheduled_end_utc > i.scheduled_start_utc
    )
        THROW 52020, N'Bệnh nhân đã có lịch hẹn khác bị chồng thời gian.', 1;

    IF EXISTS
    (
        SELECT 1 FROM inserted i
        LEFT JOIN deleted d ON d.appointment_id = i.appointment_id
        WHERE d.appointment_id IS NULL AND i.status NOT IN ('PENDING','CONFIRMED')
    )
        THROW 52021, N'Lịch mới chỉ được ở trạng thái PENDING hoặc CONFIRMED.', 1;

    IF EXISTS
    (
        SELECT 1
        FROM inserted i JOIN deleted d ON d.appointment_id = i.appointment_id
        WHERE i.status <> d.status
          AND NOT
          (
              (d.status = 'PENDING' AND i.status IN ('CONFIRMED','CANCELLED','EXPIRED'))
              OR (d.status = 'CONFIRMED' AND i.status IN ('CHECKED_IN','CANCELLED','NO_SHOW'))
              OR (d.status = 'CHECKED_IN' AND i.status IN ('IN_PROGRESS','CANCELLED'))
              OR (d.status = 'IN_PROGRESS' AND i.status IN ('COMPLETED','CANCELLED'))
          )
    )
        THROW 52022, N'Chuyển trạng thái lịch hẹn không hợp lệ.', 1;

    IF EXISTS
    (
        SELECT 1
        FROM inserted i JOIN deleted d ON d.appointment_id = i.appointment_id
        WHERE d.status IN ('COMPLETED','CANCELLED','NO_SHOW','EXPIRED')
    )
        THROW 52023, N'Lịch hẹn ở trạng thái kết thúc là bất biến.', 1;

    IF EXISTS
    (
        SELECT 1
        FROM inserted i JOIN deleted d ON d.appointment_id = i.appointment_id
        WHERE i.patient_id <> d.patient_id OR i.booked_by_user_id <> d.booked_by_user_id
    )
        THROW 52024, N'Không được đổi bệnh nhân hoặc người tạo của lịch hẹn.', 1;

    INSERT dbo.appointment_status_history
        (appointment_id, old_status, new_status, changed_by_user_id, reason, request_id)
    SELECT
        i.appointment_id,
        d.status,
        i.status,
        TRY_CONVERT(bigint, SESSION_CONTEXT(N'actor_user_id')),
        COALESCE(i.cancellation_reason, TRY_CONVERT(nvarchar(500), SESSION_CONTEXT(N'status_reason'))),
        TRY_CONVERT(uniqueidentifier, SESSION_CONTEXT(N'request_id'))
    FROM inserted i
    LEFT JOIN deleted d ON d.appointment_id = i.appointment_id
    WHERE d.appointment_id IS NULL OR d.status <> i.status;

    UPDATE s
       SET status = CASE
                        WHEN EXISTS (SELECT 1 FROM dbo.appointments a
                                     WHERE a.slot_id = s.slot_id AND a.occupies_slot = 1)
                            THEN 'BOOKED'
                        WHEN s.status = 'BOOKED' THEN 'OPEN'
                        ELSE s.status
                    END,
           updated_at_utc = SYSUTCDATETIME()
    FROM dbo.appointment_slots s
    WHERE s.slot_id IN
    (
        SELECT slot_id FROM inserted
        UNION
        SELECT slot_id FROM deleted
    );
END;
GO

CREATE OR ALTER TRIGGER dbo.trg_encounters_guard
ON dbo.encounters
AFTER INSERT, UPDATE
AS
BEGIN
    SET NOCOUNT ON;

    IF EXISTS
    (
        SELECT 1
        FROM inserted i
        JOIN dbo.appointments a ON a.appointment_id = i.appointment_id
        WHERE i.encounter_source = 'APPOINTMENT'
          AND (i.branch_id <> a.branch_id OR i.patient_id <> a.patient_id
               OR i.attending_doctor_id <> a.doctor_id)
    )
        THROW 52025, N'Lượt khám không khớp lịch hẹn về bệnh nhân/chi nhánh/bác sĩ.', 1;

    IF EXISTS
    (
        SELECT 1 FROM inserted i
        JOIN dbo.branches b ON b.branch_id = i.branch_id
        CROSS APPLY (VALUES
            (CAST((i.arrived_at_utc AT TIME ZONE 'UTC' AT TIME ZONE b.timezone_name) AS date))
        ) bd(business_date)
        WHERE NOT EXISTS
        (
            SELECT 1
            FROM dbo.doctor_branch_assignments a
            WHERE a.doctor_id = i.attending_doctor_id AND a.branch_id = i.branch_id
              AND a.is_active = 1
              AND a.effective_from <= bd.business_date
              AND (a.effective_to IS NULL OR a.effective_to >= bd.business_date)
        )
    )
        THROW 52026, N'Bác sĩ không được phân công tại chi nhánh của lượt khám.', 1;

    IF EXISTS
    (
        SELECT 1 FROM inserted i
        LEFT JOIN deleted d ON d.encounter_id = i.encounter_id
        WHERE d.encounter_id IS NULL AND i.status <> 'WAITING'
    )
        THROW 52027, N'Lượt khám mới phải bắt đầu ở trạng thái WAITING.', 1;

    IF EXISTS
    (
        SELECT 1
        FROM inserted i JOIN deleted d ON d.encounter_id = i.encounter_id
        WHERE i.status <> d.status
          AND NOT
          (
              (d.status = 'WAITING' AND i.status IN ('IN_PROGRESS','CANCELLED'))
              OR (d.status = 'IN_PROGRESS' AND i.status IN ('COMPLETED','CANCELLED'))
              OR (d.status = 'COMPLETED' AND i.status = 'SIGNED')
          )
    )
        THROW 52028, N'Chuyển trạng thái lượt khám không hợp lệ.', 1;

    IF EXISTS
    (
        SELECT 1 FROM inserted i JOIN deleted d ON d.encounter_id = i.encounter_id
        WHERE d.status IN ('SIGNED','CANCELLED')
           OR (d.status = 'COMPLETED' AND i.status <> 'SIGNED')
    )
        THROW 52029, N'Lượt khám đã hoàn tất/ký/hủy là bất biến; chỉ được ký từ COMPLETED.', 1;

    IF EXISTS
    (
        SELECT 1 FROM inserted i JOIN deleted d ON d.encounter_id = i.encounter_id
        WHERE i.appointment_id <> d.appointment_id
           OR (i.appointment_id IS NULL AND d.appointment_id IS NOT NULL)
           OR (i.appointment_id IS NOT NULL AND d.appointment_id IS NULL)
           OR i.branch_id <> d.branch_id OR i.patient_id <> d.patient_id
           OR i.encounter_source <> d.encounter_source OR i.arrived_at_utc <> d.arrived_at_utc
    )
        THROW 52030, N'Không được đổi định danh nguồn, bệnh nhân, chi nhánh hoặc giờ đến của lượt khám.', 1;
END;
GO

CREATE OR ALTER TRIGGER dbo.trg_vitals_clinical_guard
ON dbo.encounter_vital_signs
AFTER INSERT, UPDATE, DELETE
AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS
    (
        SELECT 1 FROM
        (SELECT encounter_id FROM inserted UNION SELECT encounter_id FROM deleted) x
        JOIN dbo.encounters e ON e.encounter_id = x.encounter_id
        WHERE e.status IN ('COMPLETED','SIGNED','CANCELLED')
    )
        THROW 52031, N'Không được sửa sinh hiệu sau khi lượt khám hoàn tất/ký/hủy.', 1;
END;
GO

CREATE OR ALTER TRIGGER dbo.trg_diagnoses_clinical_guard
ON dbo.encounter_diagnoses
AFTER INSERT, UPDATE, DELETE
AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS
    (
        SELECT 1 FROM
        (SELECT encounter_id FROM inserted UNION SELECT encounter_id FROM deleted) x
        JOIN dbo.encounters e ON e.encounter_id = x.encounter_id
        WHERE e.status IN ('COMPLETED','SIGNED','CANCELLED')
    )
        THROW 52032, N'Không được sửa chẩn đoán sau khi lượt khám hoàn tất/ký/hủy.', 1;
END;
GO

CREATE OR ALTER TRIGGER dbo.trg_encounter_services_clinical_guard
ON dbo.encounter_services
AFTER INSERT, UPDATE, DELETE
AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS
    (
        SELECT 1 FROM
        (SELECT encounter_id FROM inserted UNION SELECT encounter_id FROM deleted) x
        JOIN dbo.encounters e ON e.encounter_id = x.encounter_id
        WHERE e.status IN ('COMPLETED','SIGNED','CANCELLED')
    )
        THROW 52033, N'Không được sửa dịch vụ sau khi lượt khám hoàn tất/ký/hủy.', 1;

    IF EXISTS
    (
        SELECT 1 FROM inserted i JOIN deleted d ON d.encounter_service_id = i.encounter_service_id
        WHERE i.status <> d.status
          AND NOT
          (
              (d.status = 'ORDERED' AND i.status IN ('IN_PROGRESS','COMPLETED','CANCELLED'))
              OR (d.status = 'IN_PROGRESS' AND i.status IN ('COMPLETED','CANCELLED'))
          )
    )
        THROW 52034, N'Chuyển trạng thái dịch vụ không hợp lệ.', 1;
END;
GO

CREATE OR ALTER TRIGGER dbo.trg_service_results_clinical_guard
ON dbo.service_results
AFTER INSERT, UPDATE, DELETE
AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS
    (
        SELECT 1
        FROM (SELECT service_result_id, encounter_service_id FROM inserted
              UNION SELECT service_result_id, encounter_service_id FROM deleted) x
        JOIN dbo.encounter_services es ON es.encounter_service_id = x.encounter_service_id
        JOIN dbo.encounters e ON e.encounter_id = es.encounter_id
        WHERE e.status IN ('COMPLETED','SIGNED','CANCELLED')
    )
        THROW 52035, N'Không được sửa kết quả sau khi lượt khám hoàn tất/ký/hủy.', 1;

    IF EXISTS
    (
        SELECT 1 FROM inserted i JOIN deleted d ON d.service_result_id = i.service_result_id
        WHERE d.status IN ('FINAL','AMENDED','CANCELLED')
    )
        THROW 52036, N'Phiên bản kết quả đã chốt là bất biến.', 1;
END;
GO

CREATE OR ALTER TRIGGER dbo.trg_clinical_record_releases_append_only
ON dbo.clinical_record_releases
AFTER UPDATE, DELETE
AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (SELECT 1 FROM deleted)
        THROW 52040, N'Trạng thái công bố hồ sơ là append-only.', 1;
END;
GO

CREATE OR ALTER TRIGGER dbo.trg_result_values_clinical_guard
ON dbo.service_result_values
AFTER INSERT, UPDATE, DELETE
AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS
    (
        SELECT 1
        FROM (SELECT service_result_id FROM inserted UNION SELECT service_result_id FROM deleted) x
        JOIN dbo.service_results sr ON sr.service_result_id = x.service_result_id
        JOIN dbo.encounter_services es ON es.encounter_service_id = sr.encounter_service_id
        JOIN dbo.encounters e ON e.encounter_id = es.encounter_id
        WHERE sr.status IN ('FINAL','AMENDED','CANCELLED')
           OR e.status IN ('COMPLETED','SIGNED','CANCELLED')
    )
        THROW 52037, N'Không được sửa chỉ số của kết quả đã chốt hoặc lượt khám đã khóa.', 1;
END;
GO

CREATE OR ALTER TRIGGER dbo.trg_attachments_clinical_guard
ON dbo.medical_attachments
AFTER INSERT, UPDATE, DELETE
AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS
    (
        SELECT 1 FROM
        (SELECT encounter_id, encounter_service_id FROM inserted
         UNION SELECT encounter_id, encounter_service_id FROM deleted) x
        JOIN dbo.encounters e ON e.encounter_id = x.encounter_id
        WHERE e.status IN ('COMPLETED','SIGNED','CANCELLED')
    )
        THROW 52038, N'Không được sửa tệp đính kèm sau khi lượt khám hoàn tất/ký/hủy.', 1;

    IF EXISTS
    (
        SELECT 1 FROM inserted i
        JOIN dbo.encounter_services es ON es.encounter_service_id = i.encounter_service_id
        WHERE es.encounter_id <> i.encounter_id
    )
        THROW 52039, N'Tệp đính kèm dịch vụ phải thuộc cùng lượt khám.', 1;
END;
GO

CREATE OR ALTER TRIGGER dbo.trg_encounter_staff_clinical_guard
ON dbo.encounter_staff_assignments
AFTER INSERT, UPDATE, DELETE
AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS
    (
        SELECT 1 FROM
        (SELECT encounter_id FROM inserted UNION SELECT encounter_id FROM deleted) x
        JOIN dbo.encounters e ON e.encounter_id = x.encounter_id
        WHERE e.status IN ('COMPLETED','SIGNED','CANCELLED')
    )
        THROW 52040, N'Không được sửa phân công nhân sự sau khi lượt khám hoàn tất/ký/hủy.', 1;
END;
GO

CREATE OR ALTER TRIGGER dbo.trg_signatures_append_only
ON dbo.encounter_signatures
AFTER INSERT, UPDATE, DELETE
AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (SELECT 1 FROM deleted)
        THROW 52041, N'Chữ ký hồ sơ là dữ liệu append-only.', 1;
    IF EXISTS
    (
        SELECT 1 FROM inserted i JOIN dbo.encounters e ON e.encounter_id = i.encounter_id
        WHERE e.status <> 'SIGNED' OR e.signed_by_user_id <> i.signed_by_user_id
    )
        THROW 52042, N'Chữ ký chỉ được thêm sau khi lượt khám đã ký bởi đúng người dùng.', 1;
END;
GO

CREATE OR ALTER TRIGGER dbo.trg_amendments_append_only
ON dbo.encounter_amendments
AFTER INSERT, UPDATE, DELETE
AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (SELECT 1 FROM deleted)
        THROW 52043, N'Phụ lục hồ sơ là dữ liệu append-only.', 1;
    IF EXISTS
    (
        SELECT 1 FROM inserted i JOIN dbo.encounters e ON e.encounter_id = i.encounter_id
        WHERE e.status <> 'SIGNED'
    )
        THROW 52044, N'Chỉ được thêm phụ lục cho hồ sơ đã ký.', 1;
END;
GO

CREATE OR ALTER TRIGGER dbo.trg_prescriptions_guard
ON dbo.prescriptions
AFTER INSERT, UPDATE
AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS
    (
        SELECT 1 FROM inserted i
        JOIN dbo.encounters e ON e.encounter_id = i.encounter_id
        WHERE i.patient_id <> e.patient_id OR i.doctor_id <> e.attending_doctor_id OR i.branch_id <> e.branch_id
    )
        THROW 52045, N'Đơn thuốc không khớp lượt khám.', 1;

    IF EXISTS
    (
        SELECT 1 FROM inserted i
        LEFT JOIN deleted d ON d.prescription_id=i.prescription_id
        JOIN dbo.encounters e ON e.encounter_id=i.encounter_id
        WHERE d.prescription_id IS NULL AND e.status IN ('SIGNED','CANCELLED')
    )
        THROW 52062, N'Không được tạo đơn thuốc mới cho lượt khám đã ký/hủy.', 1;

    IF EXISTS
    (
        SELECT 1 FROM inserted i JOIN deleted d ON d.prescription_id = i.prescription_id
        WHERE d.status <> 'DRAFT'
          AND (i.encounter_id <> d.encounter_id OR i.patient_id <> d.patient_id
               OR i.doctor_id <> d.doctor_id OR i.branch_id <> d.branch_id
               OR COALESCE(i.clinical_notes,N'') <> COALESCE(d.clinical_notes,N'')
               OR COALESCE(i.general_instructions,N'') <> COALESCE(d.general_instructions,N''))
    )
        THROW 52046, N'Nội dung đơn thuốc sau phát hành là bất biến.', 1;
END;
GO

CREATE OR ALTER TRIGGER dbo.trg_prescription_items_guard
ON dbo.prescription_items
AFTER INSERT, UPDATE, DELETE
AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS
    (
        SELECT 1 FROM inserted i
        LEFT JOIN deleted d ON d.prescription_item_id=i.prescription_item_id
        JOIN dbo.prescriptions p ON p.prescription_id=i.prescription_id
        WHERE d.prescription_item_id IS NULL AND p.status <> 'DRAFT'
    )
        THROW 52047, N'Chỉ được thêm thuốc khi đơn ở trạng thái DRAFT.', 1;

    IF EXISTS
    (
        SELECT 1 FROM deleted d
        LEFT JOIN inserted i ON i.prescription_item_id=d.prescription_item_id
        JOIN dbo.prescriptions p ON p.prescription_id=d.prescription_id
        WHERE i.prescription_item_id IS NULL AND p.status <> 'DRAFT'
    )
        THROW 52063, N'Chỉ được xóa thuốc khi đơn ở trạng thái DRAFT.', 1;

    IF EXISTS
    (
        SELECT 1 FROM inserted i
        JOIN deleted d ON d.prescription_item_id=i.prescription_item_id
        JOIN dbo.prescriptions p ON p.prescription_id=i.prescription_id
        WHERE p.status <> 'DRAFT'
          AND (i.prescription_id<>d.prescription_id OR i.medicine_id<>d.medicine_id
               OR i.medicine_name_snapshot<>d.medicine_name_snapshot
               OR i.strength_snapshot<>d.strength_snapshot
               OR i.dosage_form_snapshot<>d.dosage_form_snapshot
               OR i.route_snapshot<>d.route_snapshot
               OR i.prescribed_quantity<>d.prescribed_quantity OR i.dose<>d.dose
               OR i.frequency<>d.frequency
               OR COALESCE(i.duration_days,-1)<>COALESCE(d.duration_days,-1)
               OR COALESCE(i.timing_instruction,N'')<>COALESCE(d.timing_instruction,N'')
               OR i.usage_instruction<>d.usage_instruction OR i.sort_order<>d.sort_order
               OR COALESCE(i.allergy_override_reason,N'')<>COALESCE(d.allergy_override_reason,N'')
               OR COALESCE(i.allergy_override_by_user_id,-1)<>COALESCE(d.allergy_override_by_user_id,-1))
    )
        THROW 52064, N'Sau phát hành chỉ hệ thống được cập nhật lượng đã cấp; nội dung kê là bất biến.', 1;
END;
GO

CREATE OR ALTER TRIGGER dbo.trg_inventory_movements_append_only
ON dbo.inventory_movements
AFTER UPDATE, DELETE
AS
BEGIN
    SET NOCOUNT ON;
    THROW 52048, N'Sổ cái tồn kho là append-only; hãy tạo bút toán đảo.', 1;
END;
GO

CREATE OR ALTER TRIGGER dbo.trg_dispensations_billing_guard
ON dbo.dispensations
AFTER INSERT, UPDATE
AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS
    (
        SELECT 1
        FROM inserted x
        JOIN dbo.prescriptions p ON p.prescription_id=x.prescription_id
        JOIN dbo.invoices i WITH (UPDLOCK,HOLDLOCK)
          ON i.encounter_id=p.encounter_id AND i.is_active_invoice=1
        WHERE i.status<>'DRAFT'
    )
        THROW 52065, N'Không được mở hoặc thay đổi phiên cấp thuốc sau khi hóa đơn đã phát hành.', 1;
END;
GO

CREATE OR ALTER TRIGGER dbo.trg_dispensation_items_append_only
ON dbo.dispensation_items
AFTER INSERT, UPDATE, DELETE
AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS
    (
        SELECT 1
        FROM inserted x
        JOIN dbo.dispensations d ON d.dispensation_id=x.dispensation_id
        JOIN dbo.prescriptions p ON p.prescription_id=d.prescription_id
        JOIN dbo.invoices i WITH (UPDLOCK,HOLDLOCK)
          ON i.encounter_id=p.encounter_id AND i.is_active_invoice=1
        WHERE i.status<>'DRAFT'
    )
        THROW 52066, N'Không được thêm dòng cấp thuốc sau khi hóa đơn đã phát hành.', 1;

    IF EXISTS (SELECT 1 FROM deleted)
        THROW 52049, N'Dòng cấp thuốc là append-only; hãy dùng nghiệp vụ đảo cấp phát.', 1;
END;
GO

CREATE OR ALTER TRIGGER dbo.trg_dispense_reversals_append_only
ON dbo.dispensation_item_reversals
AFTER UPDATE, DELETE
AS
BEGIN
    SET NOCOUNT ON;
    THROW 52050, N'Bản ghi đảo cấp thuốc là append-only.', 1;
END;
GO

CREATE OR ALTER TRIGGER dbo.trg_invoice_items_guard_and_totals
ON dbo.invoice_items
AFTER INSERT, UPDATE, DELETE
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @affected TABLE (invoice_id bigint PRIMARY KEY);
    INSERT @affected(invoice_id)
    SELECT invoice_id FROM inserted
    UNION
    SELECT invoice_id FROM deleted;

    IF EXISTS
    (
        SELECT 1 FROM @affected a JOIN dbo.invoices i ON i.invoice_id = a.invoice_id
        WHERE i.status <> 'DRAFT'
    )
        THROW 52051, N'Chỉ được thay đổi dòng khi hóa đơn ở trạng thái DRAFT.', 1;

    IF EXISTS
    (
        SELECT 1
        FROM inserted ii
        JOIN dbo.invoices inv ON inv.invoice_id = ii.invoice_id
        JOIN dbo.encounter_services es ON es.encounter_service_id = ii.encounter_service_id
        WHERE es.encounter_id <> inv.encounter_id
    )
        THROW 52052, N'Dịch vụ nguồn không thuộc lượt khám của hóa đơn.', 1;

    IF EXISTS
    (
        SELECT 1
        FROM inserted ii
        JOIN dbo.invoices inv ON inv.invoice_id = ii.invoice_id
        JOIN dbo.dispensation_items di ON di.dispensation_item_id = ii.dispensation_item_id
        JOIN dbo.prescription_items pi ON pi.prescription_item_id = di.prescription_item_id
        JOIN dbo.prescriptions p ON p.prescription_id = pi.prescription_id
        WHERE p.encounter_id <> inv.encounter_id
           OR EXISTS (SELECT 1 FROM dbo.dispensation_item_reversals r
                      WHERE r.dispensation_item_id = di.dispensation_item_id)
    )
        THROW 52053, N'Thuốc nguồn không thuộc lượt khám hoặc đã bị đảo cấp phát.', 1;

    UPDATE inv
       SET subtotal_amount = COALESCE(x.subtotal_amount, 0),
           discount_amount = COALESCE(x.discount_amount, 0),
           tax_amount = COALESCE(x.tax_amount, 0),
           updated_at_utc = SYSUTCDATETIME()
    FROM dbo.invoices inv
    JOIN @affected a ON a.invoice_id = inv.invoice_id
    OUTER APPLY
    (
        SELECT
            SUM(ii.line_subtotal) AS subtotal_amount,
            SUM(ii.discount_amount) AS discount_amount,
            SUM(ii.line_tax) AS tax_amount
        FROM dbo.invoice_items ii
        WHERE ii.invoice_id = inv.invoice_id
    ) x;
END;
GO

CREATE OR ALTER TRIGGER dbo.trg_invoices_guard
ON dbo.invoices
AFTER UPDATE, DELETE
AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (SELECT 1 FROM deleted d WHERE NOT EXISTS (SELECT 1 FROM inserted i WHERE i.invoice_id = d.invoice_id))
        THROW 52054, N'Không được xóa hóa đơn; hãy VOID.', 1;

    IF EXISTS
    (
        SELECT 1 FROM inserted i JOIN deleted d ON d.invoice_id = i.invoice_id
        WHERE d.status <> 'DRAFT'
          AND (i.encounter_id <> d.encounter_id OR i.patient_id <> d.patient_id OR i.branch_id <> d.branch_id
               OR i.subtotal_amount <> d.subtotal_amount OR i.discount_amount <> d.discount_amount
               OR i.tax_amount <> d.tax_amount OR i.insurance_amount <> d.insurance_amount)
    )
        THROW 52055, N'Nội dung tài chính hóa đơn đã phát hành là bất biến.', 1;

    IF EXISTS
    (
        SELECT 1 FROM inserted i JOIN deleted d ON d.invoice_id = i.invoice_id
        WHERE i.status <> d.status
          AND NOT
          (
              (d.status = 'DRAFT' AND i.status IN ('ISSUED','PARTIALLY_PAID','PAID','VOID'))
              OR (d.status = 'ISSUED' AND i.status IN ('PARTIALLY_PAID','PAID','VOID'))
              OR (d.status = 'PARTIALLY_PAID' AND i.status IN ('PAID','ISSUED'))
              OR (d.status = 'PAID' AND i.status IN ('PARTIALLY_PAID','ISSUED'))
          )
    )
        THROW 52056, N'Chuyển trạng thái hóa đơn không hợp lệ.', 1;
END;
GO

CREATE OR ALTER TRIGGER dbo.trg_financial_allocations_append_only
ON dbo.payment_allocations
AFTER UPDATE, DELETE
AS
BEGIN
    SET NOCOUNT ON;
    THROW 52057, N'Phân bổ thanh toán là append-only; điều chỉnh bằng hoàn tiền.', 1;
END;
GO

CREATE OR ALTER TRIGGER dbo.trg_refund_allocations_append_only
ON dbo.refund_allocations
AFTER UPDATE, DELETE
AS
BEGIN
    SET NOCOUNT ON;
    THROW 52058, N'Phân bổ hoàn tiền là append-only.', 1;
END;
GO

CREATE OR ALTER TRIGGER dbo.trg_payments_no_delete
ON dbo.payments
AFTER UPDATE, DELETE
AS
BEGIN
    SET NOCOUNT ON;
    THROW 52059, N'Thanh toán là append-only; không được sửa hoặc xóa.', 1;
END;
GO

CREATE OR ALTER TRIGGER dbo.trg_refunds_no_delete
ON dbo.payment_refunds
AFTER UPDATE, DELETE
AS
BEGIN
    SET NOCOUNT ON;
    THROW 52060, N'Hoàn tiền là append-only; không được sửa hoặc xóa.', 1;
END;
GO

CREATE OR ALTER TRIGGER dbo.trg_audit_logs_append_only
ON dbo.audit_logs
AFTER UPDATE, DELETE
AS
BEGIN
    SET NOCOUNT ON;
    THROW 52061, N'Nhật ký kiểm toán là append-only.', 1;
END;
GO

CREATE OR ALTER TRIGGER dbo.trg_service_branch_prices_no_overlap
ON dbo.service_branch_prices
AFTER INSERT, UPDATE
AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS
    (
        SELECT 1
        FROM inserted i
        JOIN dbo.service_branch_prices p
          ON p.branch_id = i.branch_id
         AND p.service_id = i.service_id
         AND p.service_branch_price_id <> i.service_branch_price_id
         AND p.effective_from <= COALESCE(i.effective_to, CONVERT(date,'99991231'))
         AND i.effective_from <= COALESCE(p.effective_to, CONVERT(date,'99991231'))
    )
        THROW 52062, N'Khoảng hiệu lực giá dịch vụ theo chi nhánh bị chồng nhau.', 1;
END;
GO

/*=============================================================================
  14. COMMAND PROCEDURES - KHỞI TẠO, NHÂN SỰ, RBAC VÀ BỆNH NHÂN
=============================================================================*/

CREATE OR ALTER PROCEDURE dbo.sp_catalog_create_branch
    @actor_user_id bigint, @code varchar(20), @name nvarchar(200),
    @address_line nvarchar(300), @ward nvarchar(100)=NULL,
    @district nvarchar(100)=NULL, @province nvarchar(100)=NULL,
    @phone varchar(20)=NULL, @email varchar(254)=NULL,
    @medical_license_no nvarchar(100)=NULL, @timezone_name sysname,
    @booking_horizon_days smallint, @online_hold_minutes smallint,
    @cancellation_deadline_minutes int, @check_in_early_minutes smallint,
    @check_in_late_minutes smallint, @branch_id bigint OUTPUT,
    @walk_in_max_wait_minutes smallint=45
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    EXEC dbo.sp_assert_permission @actor_user_id,'MASTER_DATA_MANAGE',NULL;
    IF NOT EXISTS (SELECT 1 FROM sys.time_zone_info WHERE name=@timezone_name)
        THROW 53620,N'Múi giờ Windows không hợp lệ.',1;
    BEGIN TRY
        BEGIN TRANSACTION;
        INSERT dbo.branches(branch_code,branch_name,address_line,ward,district,province,
            phone,email,medical_license_no,timezone_name,booking_horizon_days,
            online_hold_minutes,cancellation_deadline_minutes,check_in_early_minutes,
            check_in_late_minutes,walk_in_max_wait_minutes)
        VALUES(@code,@name,@address_line,@ward,@district,@province,@phone,@email,
            @medical_license_no,@timezone_name,@booking_horizon_days,
            @online_hold_minutes,@cancellation_deadline_minutes,@check_in_early_minutes,
            @check_in_late_minutes,@walk_in_max_wait_minutes);
        SET @branch_id=SCOPE_IDENTITY();
        EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'BRANCH_CREATED','BRANCH',@code;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER TRIGGER dbo.trg_patient_merge_history_append_only
ON dbo.patient_merge_history
AFTER UPDATE, DELETE
AS
BEGIN
    SET NOCOUNT ON;
    THROW 52063,N'Lịch sử gộp hồ sơ là append-only.',1;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_catalog_update_branch
    @actor_user_id bigint, @branch_id bigint, @name nvarchar(200),
    @address_line nvarchar(300), @ward nvarchar(100)=NULL,
    @district nvarchar(100)=NULL, @province nvarchar(100)=NULL,
    @phone varchar(20)=NULL, @email varchar(254)=NULL,
    @medical_license_no nvarchar(100)=NULL, @timezone_name sysname,
    @booking_horizon_days smallint, @online_hold_minutes smallint,
    @cancellation_deadline_minutes int, @check_in_early_minutes smallint,
    @check_in_late_minutes smallint, @is_active bit,
    @expected_row_ver varbinary(8),
    @walk_in_max_wait_minutes smallint=NULL
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    EXEC dbo.sp_assert_permission @actor_user_id,'MASTER_DATA_MANAGE',NULL;
    IF NOT EXISTS (SELECT 1 FROM sys.time_zone_info WHERE name=@timezone_name)
        THROW 53620,N'Múi giờ Windows không hợp lệ.',1;
    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @old_timezone sysname, @old_active bit;
        SELECT @old_timezone=timezone_name,@old_active=is_active
        FROM dbo.branches WITH (UPDLOCK,HOLDLOCK)
        WHERE branch_id=@branch_id AND row_ver=@expected_row_ver;
        IF @old_timezone IS NULL
        BEGIN
            IF NOT EXISTS (SELECT 1 FROM dbo.branches WHERE branch_id=@branch_id)
                THROW 53621,N'Chi nhánh không tồn tại.',1;
            THROW 53622,N'Chi nhánh đã được cập nhật bởi phiên khác.',1;
        END;
        IF (@old_timezone<>@timezone_name OR (@old_active=1 AND @is_active=0))
           AND EXISTS (SELECT 1 FROM dbo.appointments
                       WHERE branch_id=@branch_id AND status IN ('PENDING','CONFIRMED','CHECKED_IN','IN_PROGRESS')
                         AND scheduled_start_utc>=SYSUTCDATETIME())
            THROW 53623,N'Chi nhánh có lịch hẹn tương lai; không thể đổi múi giờ hoặc tạm ngừng.',1;
        IF (@old_timezone<>@timezone_name OR (@old_active=1 AND @is_active=0))
           AND EXISTS (SELECT 1 FROM dbo.appointment_slots
                       WHERE branch_id=@branch_id AND starts_at_utc>=SYSUTCDATETIME())
            THROW 53623,N'Chi nhánh đã có slot tương lai; không thể đổi múi giờ hoặc tạm ngừng.',1;
        UPDATE dbo.branches SET branch_name=@name,address_line=@address_line,ward=@ward,
            district=@district,province=@province,phone=@phone,email=@email,
            medical_license_no=@medical_license_no,timezone_name=@timezone_name,
            booking_horizon_days=@booking_horizon_days,online_hold_minutes=@online_hold_minutes,
            cancellation_deadline_minutes=@cancellation_deadline_minutes,
            check_in_early_minutes=@check_in_early_minutes,
            check_in_late_minutes=@check_in_late_minutes,
            walk_in_max_wait_minutes=COALESCE(@walk_in_max_wait_minutes,walk_in_max_wait_minutes),is_active=@is_active,
            updated_at_utc=SYSUTCDATETIME()
        WHERE branch_id=@branch_id AND row_ver=@expected_row_ver;
        IF @@ROWCOUNT=0 THROW 53622,N'Chi nhánh đã được cập nhật bởi phiên khác.',1;
        DECLARE @entity_id varchar(100)=CONVERT(varchar(100),@branch_id);
        EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'BRANCH_UPDATED','BRANCH',@entity_id;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_catalog_create_specialty
    @actor_user_id bigint, @code varchar(30), @name nvarchar(150),
    @description nvarchar(1000)=NULL, @specialty_id bigint OUTPUT
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    EXEC dbo.sp_assert_permission @actor_user_id,'MASTER_DATA_MANAGE',NULL;
    BEGIN TRY
        BEGIN TRANSACTION;
        INSERT dbo.specialties(specialty_code,specialty_name,description)
        VALUES(@code,@name,@description);
        SET @specialty_id=SCOPE_IDENTITY();
        DECLARE @entity_id varchar(100)=CONVERT(varchar(100),@specialty_id);
        EXEC dbo.sp_write_audit @actor_user_id,NULL,'SPECIALTY_CREATED','SPECIALTY',@entity_id;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_catalog_update_specialty
    @actor_user_id bigint, @specialty_id bigint, @name nvarchar(150),
    @description nvarchar(1000)=NULL, @is_active bit,
    @expected_row_ver varbinary(8)
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    EXEC dbo.sp_assert_permission @actor_user_id,'MASTER_DATA_MANAGE',NULL;
    BEGIN TRY
        BEGIN TRANSACTION;
        IF @is_active=0 AND EXISTS (SELECT 1 FROM dbo.services
            WHERE specialty_id=@specialty_id AND is_active=1)
            THROW 53624,N'Chuyên khoa đang được dịch vụ hoạt động sử dụng.',1;
        UPDATE dbo.specialties SET specialty_name=@name,description=@description,is_active=@is_active
        WHERE specialty_id=@specialty_id AND row_ver=@expected_row_ver;
        IF @@ROWCOUNT=0
        BEGIN
            IF NOT EXISTS (SELECT 1 FROM dbo.specialties WHERE specialty_id=@specialty_id)
                THROW 53625,N'Chuyên khoa không tồn tại.',1;
            THROW 53626,N'Chuyên khoa đã được cập nhật bởi phiên khác.',1;
        END;
        DECLARE @entity_id varchar(100)=CONVERT(varchar(100),@specialty_id);
        EXEC dbo.sp_write_audit @actor_user_id,NULL,'SPECIALTY_UPDATED','SPECIALTY',@entity_id;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_catalog_create_category
    @actor_user_id bigint, @code varchar(30), @name nvarchar(150),
    @display_order int, @category_id bigint OUTPUT
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    EXEC dbo.sp_assert_permission @actor_user_id,'MASTER_DATA_MANAGE',NULL;
    BEGIN TRY
        BEGIN TRANSACTION;
        INSERT dbo.service_categories(category_code,category_name,display_order)
        VALUES(@code,@name,@display_order);
        SET @category_id=SCOPE_IDENTITY();
        DECLARE @entity_id varchar(100)=CONVERT(varchar(100),@category_id);
        EXEC dbo.sp_write_audit @actor_user_id,NULL,'SERVICE_CATEGORY_CREATED','SERVICE_CATEGORY',@entity_id;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_catalog_update_category
    @actor_user_id bigint, @category_id bigint, @name nvarchar(150),
    @display_order int, @is_active bit, @expected_row_ver varbinary(8)
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    EXEC dbo.sp_assert_permission @actor_user_id,'MASTER_DATA_MANAGE',NULL;
    BEGIN TRY
        BEGIN TRANSACTION;
        IF @is_active=0 AND EXISTS (SELECT 1 FROM dbo.services
            WHERE service_category_id=@category_id AND is_active=1)
            THROW 53627,N'Nhóm đang được dịch vụ hoạt động sử dụng.',1;
        UPDATE dbo.service_categories SET category_name=@name,display_order=@display_order,
            is_active=@is_active
        WHERE service_category_id=@category_id AND row_ver=@expected_row_ver;
        IF @@ROWCOUNT=0
        BEGIN
            IF NOT EXISTS (SELECT 1 FROM dbo.service_categories WHERE service_category_id=@category_id)
                THROW 53628,N'Nhóm dịch vụ không tồn tại.',1;
            THROW 53629,N'Nhóm dịch vụ đã được cập nhật bởi phiên khác.',1;
        END;
        DECLARE @entity_id varchar(100)=CONVERT(varchar(100),@category_id);
        EXEC dbo.sp_write_audit @actor_user_id,NULL,'SERVICE_CATEGORY_UPDATED','SERVICE_CATEGORY',@entity_id;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_create_room
    @actor_user_id bigint,
    @branch_id bigint,
    @room_code varchar(30),
    @room_name nvarchar(150),
    @room_type varchar(30),
    @floor_no smallint = NULL,
    @capacity smallint = 1,
    @room_id bigint OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    EXEC dbo.sp_assert_permission @actor_user_id,'MASTER_DATA_MANAGE',@branch_id;
    BEGIN TRY
        BEGIN TRANSACTION;
        IF NOT EXISTS (SELECT 1 FROM dbo.branches WITH (UPDLOCK,HOLDLOCK)
                       WHERE branch_id=@branch_id AND is_active=1)
            THROW 52990,N'Chi nhánh không tồn tại hoặc đã ngừng.',1;
        INSERT dbo.rooms(branch_id,room_code,room_name,room_type,floor_no,capacity,is_active)
        VALUES(@branch_id,@room_code,@room_name,@room_type,@floor_no,@capacity,1);
        SET @room_id=SCOPE_IDENTITY();
        DECLARE @entity_id varchar(100)=CONVERT(varchar(100),@room_id);
        EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'ROOM_CREATED','ROOM',@entity_id;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_update_room
    @actor_user_id bigint,
    @branch_id bigint,
    @room_id bigint,
    @room_name nvarchar(150),
    @room_type varchar(30),
    @floor_no smallint = NULL,
    @capacity smallint,
    @is_active bit,
    @expected_row_ver varbinary(8)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    EXEC dbo.sp_assert_permission @actor_user_id,'MASTER_DATA_MANAGE',@branch_id;
    BEGIN TRY
        BEGIN TRANSACTION;
        IF @capacity<(SELECT COUNT(*) FROM dbo.encounters WITH (UPDLOCK,HOLDLOCK)
                      WHERE room_id=@room_id AND is_in_progress=1)
            THROW 53602,N'Sức chứa mới thấp hơn số lượt đang khám trong phòng.',1;
        IF EXISTS (SELECT 1 FROM dbo.doctor_working_schedules w
            WHERE w.room_id=@room_id AND w.is_active=1
              AND (w.effective_to IS NULL OR w.effective_to>=CONVERT(date,SYSUTCDATETIME()))
              AND @capacity<(SELECT COUNT(*) FROM dbo.doctor_working_schedules overlap_schedule
                  WHERE overlap_schedule.room_id=@room_id AND overlap_schedule.is_active=1
                    AND overlap_schedule.weekday_iso=w.weekday_iso
                    AND overlap_schedule.local_start_time<w.local_end_time
                    AND overlap_schedule.local_end_time>w.local_start_time
                    AND overlap_schedule.effective_from<=COALESCE(w.effective_to,CONVERT(date,'99991231'))
                    AND w.effective_from<=COALESCE(overlap_schedule.effective_to,CONVERT(date,'99991231'))))
            THROW 53602,N'Sức chứa mới thấp hơn số bác sĩ đã xếp ca trong phòng.',1;
        IF EXISTS (SELECT 1 FROM dbo.appointment_slots s
            WHERE s.room_id=@room_id AND s.status<>'CANCELLED' AND s.ends_at_utc>SYSUTCDATETIME()
              AND @capacity<(SELECT COUNT(*) FROM dbo.appointment_slots overlap_slot
                  WHERE overlap_slot.room_id=@room_id AND overlap_slot.status<>'CANCELLED'
                    AND overlap_slot.starts_at_utc<=s.starts_at_utc
                    AND overlap_slot.ends_at_utc>s.starts_at_utc))
            THROW 53602,N'Sức chứa mới thấp hơn số slot đã phân trong phòng.',1;
        UPDATE dbo.rooms
           SET room_name=@room_name, room_type=@room_type, floor_no=@floor_no,
               capacity=@capacity, is_active=@is_active, updated_at_utc=SYSUTCDATETIME()
         WHERE room_id=@room_id AND branch_id=@branch_id AND row_ver=@expected_row_ver;
        IF @@ROWCOUNT=0
        BEGIN
            IF NOT EXISTS (SELECT 1 FROM dbo.rooms WHERE room_id=@room_id AND branch_id=@branch_id)
                THROW 53600,N'Phòng không tồn tại trong chi nhánh.',1;
            THROW 53601,N'Phòng đã được cập nhật bởi phiên khác.',1;
        END;
        DECLARE @entity_id varchar(100)=CONVERT(varchar(100),@room_id);
        EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'ROOM_UPDATED','ROOM',@entity_id;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_assert_service_result_schema
    @schema_json nvarchar(max),
    @result_json nvarchar(max)=NULL,
    @validate_result bit=0
AS
BEGIN
    SET NOCOUNT ON;
    IF @schema_json IS NULL RETURN;
    IF ISJSON(@schema_json)<>1 OR LEFT(LTRIM(@schema_json),1)<>N'{'
        THROW 53612,N'Schema kết quả phải là JSON object hợp lệ.',1;
    IF (SELECT COUNT(*) FROM OPENJSON(@schema_json)
        WHERE [key]='type' AND [type]=1 AND value='object')<>1
       OR (SELECT COUNT(*) FROM OPENJSON(@schema_json)
        WHERE [key]='additionalProperties' AND [type]=3 AND value='false')<>1
       OR (SELECT COUNT(*) FROM OPENJSON(@schema_json) WHERE [key]='required' AND [type]=4)<>1
       OR (SELECT COUNT(*) FROM OPENJSON(@schema_json) WHERE [key]='properties' AND [type]=5)<>1
       OR EXISTS (SELECT 1 FROM OPENJSON(@schema_json)
                  WHERE [key] NOT IN ('type','additionalProperties','required','properties'))
       OR EXISTS (SELECT 1 FROM OPENJSON(@schema_json)
                  GROUP BY [key] COLLATE Latin1_General_100_BIN2 HAVING COUNT(*)>1)
        THROW 53612,N'Schema kết quả chỉ hỗ trợ object đóng với required và properties.',1;

    DECLARE @properties nvarchar(max)=JSON_QUERY(@schema_json,'$.properties'),
            @required nvarchar(max)=JSON_QUERY(@schema_json,'$.required');
    IF (SELECT COUNT(*) FROM OPENJSON(@properties)) NOT BETWEEN 1 AND 30
        THROW 53612,N'Schema kết quả phải có từ 1 đến 30 trường.',1;
    IF EXISTS (SELECT 1 FROM OPENJSON(@properties) p
               WHERE LEN(p.[key]) NOT BETWEEN 1 AND 64
                  OR p.[key] COLLATE Latin1_General_100_BIN2 NOT LIKE '[A-Za-z]%'
                  OR p.[key] COLLATE Latin1_General_100_BIN2 LIKE '%[^A-Za-z0-9_]%'
                  OR p.[type]<>5)
       OR EXISTS (SELECT 1 FROM OPENJSON(@properties) p
                  GROUP BY p.[key] COLLATE Latin1_General_100_BIN2 HAVING COUNT(*)>1)
        THROW 53612,N'Tên hoặc định nghĩa trường kết quả không hợp lệ.',1;
    IF EXISTS
    (
        SELECT 1 FROM OPENJSON(@properties) p
        WHERE (SELECT COUNT(*) FROM OPENJSON(p.value) d
               WHERE d.[key]='type' AND d.[type]=1
                 AND d.value IN ('string','number','integer','boolean'))<>1
           OR (SELECT COUNT(*) FROM OPENJSON(p.value) d
               WHERE d.[key]='title' AND d.[type]=1)<>1
           OR NULLIF(LTRIM(RTRIM(JSON_VALUE(p.value,'$.title'))),N'') IS NULL
           OR LEN(JSON_VALUE(p.value,'$.title'))>100
           OR EXISTS (SELECT 1 FROM OPENJSON(p.value) d
                      WHERE d.[key] NOT IN ('type','title','unit','minLength','maxLength','minimum','maximum','enum'))
           OR EXISTS (SELECT 1 FROM OPENJSON(p.value) d
                      GROUP BY d.[key] COLLATE Latin1_General_100_BIN2 HAVING COUNT(*)>1)
           OR EXISTS (SELECT 1 FROM OPENJSON(p.value) d
                      WHERE d.[key]='unit' AND (d.[type]<>1 OR LEN(d.value)>40 OR NULLIF(LTRIM(RTRIM(d.value)),N'') IS NULL))
           OR (JSON_VALUE(p.value,'$.type')='string' AND
              (EXISTS (SELECT 1 FROM OPENJSON(p.value) d WHERE d.[key] IN ('minimum','maximum'))
               OR EXISTS (SELECT 1 FROM OPENJSON(p.value) d WHERE d.[key] IN ('minLength','maxLength')
                  AND (d.[type]<>2 OR TRY_CONVERT(int,d.value) IS NULL
                       OR TRY_CONVERT(decimal(38,10),d.value)<>TRY_CONVERT(int,d.value)
                       OR TRY_CONVERT(int,d.value) NOT BETWEEN 0 AND 10000))
               OR (JSON_VALUE(p.value,'$.minLength') IS NOT NULL AND JSON_VALUE(p.value,'$.maxLength') IS NOT NULL
                   AND TRY_CONVERT(int,JSON_VALUE(p.value,'$.minLength'))>TRY_CONVERT(int,JSON_VALUE(p.value,'$.maxLength')))))
           OR (JSON_VALUE(p.value,'$.type') IN ('number','integer') AND
              (EXISTS (SELECT 1 FROM OPENJSON(p.value) d WHERE d.[key] IN ('minLength','maxLength','enum'))
               OR EXISTS (SELECT 1 FROM OPENJSON(p.value) d WHERE d.[key] IN ('minimum','maximum')
                  AND (d.[type]<>2 OR TRY_CONVERT(decimal(38,10),d.value) IS NULL))
               OR (JSON_VALUE(p.value,'$.minimum') IS NOT NULL AND JSON_VALUE(p.value,'$.maximum') IS NOT NULL
                   AND TRY_CONVERT(decimal(38,10),JSON_VALUE(p.value,'$.minimum'))
                       >TRY_CONVERT(decimal(38,10),JSON_VALUE(p.value,'$.maximum')))))
           OR (JSON_VALUE(p.value,'$.type')='boolean' AND
               EXISTS (SELECT 1 FROM OPENJSON(p.value) d
                       WHERE d.[key] IN ('unit','minLength','maxLength','minimum','maximum','enum')))
           OR EXISTS (SELECT 1 FROM OPENJSON(p.value) d WHERE d.[key]='enum' AND d.[type]<>4)
    )
        THROW 53612,N'Ràng buộc trường trong schema kết quả không hợp lệ.',1;
    IF EXISTS
    (
        SELECT 1 FROM OPENJSON(@properties) p
        WHERE JSON_QUERY(p.value,'$.enum') IS NOT NULL
          AND ((SELECT COUNT(*) FROM OPENJSON(JSON_QUERY(p.value,'$.enum'))) NOT BETWEEN 1 AND 50
            OR EXISTS (SELECT 1 FROM OPENJSON(JSON_QUERY(p.value,'$.enum')) e
                       WHERE e.[type]<>1 OR NULLIF(LTRIM(RTRIM(e.value)),N'') IS NULL OR LEN(e.value)>200)
            OR EXISTS (SELECT 1 FROM OPENJSON(JSON_QUERY(p.value,'$.enum')) e
                       GROUP BY e.value COLLATE Latin1_General_100_BIN2 HAVING COUNT(*)>1))
    )
        THROW 53612,N'Danh sách enum trong schema kết quả không hợp lệ.',1;
    IF (SELECT COUNT(*) FROM OPENJSON(@required))>30
       OR EXISTS (SELECT 1 FROM OPENJSON(@required) r WHERE r.[type]<>1)
       OR EXISTS (SELECT 1 FROM OPENJSON(@required) r
                  GROUP BY r.value COLLATE Latin1_General_100_BIN2 HAVING COUNT(*)>1)
       OR EXISTS (SELECT 1 FROM OPENJSON(@required) r WHERE NOT EXISTS
                  (SELECT 1 FROM OPENJSON(@properties) p
                   WHERE p.[key] COLLATE Latin1_General_100_BIN2=r.value COLLATE Latin1_General_100_BIN2))
        THROW 53612,N'Danh sách required của schema kết quả không hợp lệ.',1;

    IF @validate_result=0 RETURN;
    IF @result_json IS NULL OR ISJSON(@result_json)<>1 OR LEFT(LTRIM(@result_json),1)<>N'{'
        THROW 53267,N'Kết quả phải là JSON object theo schema dịch vụ.',1;
    IF EXISTS (SELECT 1 FROM OPENJSON(@result_json) v WHERE NOT EXISTS
               (SELECT 1 FROM OPENJSON(@properties) p
                WHERE p.[key] COLLATE Latin1_General_100_BIN2=v.[key] COLLATE Latin1_General_100_BIN2))
       OR EXISTS (SELECT 1 FROM OPENJSON(@result_json) v
                  GROUP BY v.[key] COLLATE Latin1_General_100_BIN2 HAVING COUNT(*)>1)
       OR EXISTS (SELECT 1 FROM OPENJSON(@required) r WHERE NOT EXISTS
                  (SELECT 1 FROM OPENJSON(@result_json) v
                   WHERE v.[key] COLLATE Latin1_General_100_BIN2=r.value COLLATE Latin1_General_100_BIN2
                     AND v.[type]<>0))
        THROW 53267,N'Kết quả thiếu trường bắt buộc hoặc có trường ngoài schema.',1;
    IF EXISTS
    (
        SELECT 1
        FROM OPENJSON(@result_json) v
        JOIN OPENJSON(@properties) p
          ON p.[key] COLLATE Latin1_General_100_BIN2=v.[key] COLLATE Latin1_General_100_BIN2
        WHERE v.[type]=0
           OR (JSON_VALUE(p.value,'$.type')='string' AND
              (v.[type]<>1
               OR (JSON_VALUE(p.value,'$.minLength') IS NOT NULL
                   AND LEN(v.value)<TRY_CONVERT(int,JSON_VALUE(p.value,'$.minLength')))
               OR (JSON_VALUE(p.value,'$.maxLength') IS NOT NULL
                   AND LEN(v.value)>TRY_CONVERT(int,JSON_VALUE(p.value,'$.maxLength')))
               OR (JSON_QUERY(p.value,'$.enum') IS NOT NULL AND NOT EXISTS
                   (SELECT 1 FROM OPENJSON(JSON_QUERY(p.value,'$.enum')) e
                    WHERE e.value COLLATE Latin1_General_100_BIN2=v.value COLLATE Latin1_General_100_BIN2))))
           OR (JSON_VALUE(p.value,'$.type')='number' AND
              (v.[type]<>2 OR TRY_CONVERT(decimal(38,10),v.value) IS NULL
               OR (JSON_VALUE(p.value,'$.minimum') IS NOT NULL
                   AND TRY_CONVERT(decimal(38,10),v.value)<TRY_CONVERT(decimal(38,10),JSON_VALUE(p.value,'$.minimum')))
               OR (JSON_VALUE(p.value,'$.maximum') IS NOT NULL
                   AND TRY_CONVERT(decimal(38,10),v.value)>TRY_CONVERT(decimal(38,10),JSON_VALUE(p.value,'$.maximum')))))
           OR (JSON_VALUE(p.value,'$.type')='integer' AND
              (v.[type]<>2 OR TRY_CONVERT(decimal(38,10),v.value) IS NULL
               OR TRY_CONVERT(decimal(38,10),v.value)<>FLOOR(TRY_CONVERT(decimal(38,10),v.value))
               OR (JSON_VALUE(p.value,'$.minimum') IS NOT NULL
                   AND TRY_CONVERT(decimal(38,10),v.value)<TRY_CONVERT(decimal(38,10),JSON_VALUE(p.value,'$.minimum')))
               OR (JSON_VALUE(p.value,'$.maximum') IS NOT NULL
                   AND TRY_CONVERT(decimal(38,10),v.value)>TRY_CONVERT(decimal(38,10),JSON_VALUE(p.value,'$.maximum')))))
           OR (JSON_VALUE(p.value,'$.type')='boolean' AND v.[type]<>3)
    )
        THROW 53267,N'Kiểu hoặc giá trị kết quả không khớp schema dịch vụ.',1;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_create_service
    @actor_user_id bigint,
    @branch_id bigint,
    @service_category_id bigint,
    @specialty_id bigint = NULL,
    @service_code varchar(30),
    @service_name nvarchar(200),
    @service_type varchar(30),
    @default_duration_min smallint,
    @current_price decimal(19,2),
    @requires_doctor bit = 1,
    @service_id bigint OUTPUT,
    @result_schema_json nvarchar(max)=NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    -- Dịch vụ là danh mục cấp tổ chức; chỉ assignment toàn cục mới được sửa.
    EXEC dbo.sp_assert_permission @actor_user_id,'MASTER_DATA_MANAGE',NULL;
    EXEC dbo.sp_assert_service_result_schema @schema_json=@result_schema_json;
    BEGIN TRY
        BEGIN TRANSACTION;
        IF NOT EXISTS (SELECT 1 FROM dbo.service_categories WHERE service_category_id=@service_category_id AND is_active=1)
            THROW 53602,N'Nhóm dịch vụ không tồn tại hoặc đã ngừng.',1;
        IF @specialty_id IS NOT NULL
           AND NOT EXISTS (SELECT 1 FROM dbo.specialties WHERE specialty_id=@specialty_id AND is_active=1)
            THROW 53603,N'Chuyên khoa không tồn tại hoặc đã ngừng.',1;
        INSERT dbo.services
            (service_category_id,specialty_id,service_code,service_name,service_type,
             default_duration_min,current_price,requires_doctor,result_schema_json,is_active)
        VALUES
            (@service_category_id,@specialty_id,@service_code,@service_name,@service_type,
             @default_duration_min,@current_price,@requires_doctor,@result_schema_json,1);
        SET @service_id=SCOPE_IDENTITY();
        DECLARE @entity_id varchar(100)=CONVERT(varchar(100),@service_id);
        EXEC dbo.sp_write_audit @actor_user_id,NULL,'SERVICE_CREATED','SERVICE',@entity_id;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_update_service
    @actor_user_id bigint,
    @service_id bigint,
    @service_category_id bigint,
    @specialty_id bigint = NULL,
    @service_name nvarchar(200),
    @service_type varchar(30),
    @default_duration_min smallint,
    @current_price decimal(19,2),
    @requires_doctor bit,
    @is_active bit,
    @expected_row_ver varbinary(8),
    @result_schema_json nvarchar(max)=NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    EXEC dbo.sp_assert_permission @actor_user_id,'MASTER_DATA_MANAGE',NULL;
    EXEC dbo.sp_assert_service_result_schema @schema_json=@result_schema_json;
    BEGIN TRY
        BEGIN TRANSACTION;
        IF NOT EXISTS (SELECT 1 FROM dbo.service_categories WHERE service_category_id=@service_category_id AND is_active=1)
            THROW 53602,N'Nhóm dịch vụ không tồn tại hoặc đã ngừng.',1;
        IF @specialty_id IS NOT NULL
           AND NOT EXISTS (SELECT 1 FROM dbo.specialties WHERE specialty_id=@specialty_id AND is_active=1)
            THROW 53603,N'Chuyên khoa không tồn tại hoặc đã ngừng.',1;
        UPDATE dbo.services
           SET service_category_id=@service_category_id, specialty_id=@specialty_id,
               service_name=@service_name, service_type=@service_type,
               default_duration_min=@default_duration_min, current_price=@current_price,
               requires_doctor=@requires_doctor, result_schema_json=@result_schema_json,
               is_active=@is_active,
               updated_at_utc=SYSUTCDATETIME()
         WHERE service_id=@service_id AND row_ver=@expected_row_ver;
        IF @@ROWCOUNT=0
        BEGIN
            IF NOT EXISTS (SELECT 1 FROM dbo.services WHERE service_id=@service_id)
                THROW 53604,N'Dịch vụ không tồn tại.',1;
            THROW 53605,N'Dịch vụ đã được cập nhật bởi phiên khác.',1;
        END;
        DECLARE @entity_id varchar(100)=CONVERT(varchar(100),@service_id);
        EXEC dbo.sp_write_audit @actor_user_id,NULL,'SERVICE_UPDATED','SERVICE',@entity_id;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_set_branch_service_price
    @actor_user_id bigint,
    @branch_id bigint,
    @service_id bigint,
    @price_amount decimal(19,2),
    @effective_from date,
    @is_available bit = 1,
    @service_branch_price_id bigint OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    EXEC dbo.sp_assert_permission @actor_user_id,'MASTER_DATA_MANAGE',@branch_id;
    IF @price_amount < 0 THROW 53606,N'Giá dịch vụ không được âm.',1;

    DECLARE @business_date date;
    EXEC dbo.sp_get_branch_business_date @branch_id,NULL,@business_date OUTPUT;
    IF @effective_from < @business_date
        THROW 53607,N'Không được tạo giá hồi tố trước ngày nghiệp vụ hiện tại.',1;

    BEGIN TRY
        BEGIN TRANSACTION;
        IF NOT EXISTS (SELECT 1 FROM dbo.branches WHERE branch_id=@branch_id AND is_active=1)
            THROW 53608,N'Chi nhánh không tồn tại hoặc đã ngừng.',1;
        IF NOT EXISTS (SELECT 1 FROM dbo.services WHERE service_id=@service_id AND is_active=1)
            THROW 53609,N'Dịch vụ không tồn tại hoặc đã ngừng.',1;

        DECLARE @lock_result int;
        DECLARE @lock_resource nvarchar(255)=CONCAT(N'catalog-price:',@branch_id,N':',@service_id);
        EXEC @lock_result=sys.sp_getapplock
            @Resource=@lock_resource,
            @LockMode='Exclusive',@LockOwner='Transaction',@LockTimeout=10000;
        IF @lock_result<0 THROW 53610,N'Không thể khóa lịch sử giá dịch vụ.',1;

        IF EXISTS
           (SELECT 1 FROM dbo.service_branch_prices WITH (UPDLOCK,HOLDLOCK)
            WHERE branch_id=@branch_id AND service_id=@service_id AND effective_from=@effective_from)
            THROW 53611,N'Giá tại ngày hiệu lực này đã tồn tại.',1;

        DECLARE @next_start date =
           (SELECT MIN(effective_from) FROM dbo.service_branch_prices
            WHERE branch_id=@branch_id AND service_id=@service_id AND effective_from>@effective_from);

        UPDATE dbo.service_branch_prices
           SET effective_to=DATEADD(day,-1,@effective_from)
         WHERE service_branch_price_id=
           (SELECT TOP(1) service_branch_price_id FROM dbo.service_branch_prices
            WHERE branch_id=@branch_id AND service_id=@service_id AND effective_from<@effective_from
            ORDER BY effective_from DESC)
           AND (effective_to IS NULL OR effective_to>=@effective_from);

        INSERT dbo.service_branch_prices
            (branch_id,service_id,price_amount,currency_code,effective_from,effective_to,
             is_available,created_by_user_id)
        VALUES
            (@branch_id,@service_id,@price_amount,'VND',@effective_from,
             CASE WHEN @next_start IS NULL THEN NULL ELSE DATEADD(day,-1,@next_start) END,
             @is_available,@actor_user_id);
        SET @service_branch_price_id=SCOPE_IDENTITY();

        DECLARE @entity_id varchar(100)=CONVERT(varchar(100),@service_branch_price_id);
        DECLARE @new_values nvarchar(max)=CONCAT(N'{"serviceId":',@service_id,
            N',"price":',CONVERT(varchar(30),@price_amount),N',"effectiveFrom":"',
            CONVERT(char(10),@effective_from,23),N'","available":',
            CASE WHEN @is_available=1 THEN N'true' ELSE N'false' END,N'}');
        EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'SERVICE_BRANCH_PRICE_SET',
             'SERVICE_BRANCH_PRICE',@entity_id,NULL,@new_values;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_assign_doctor_service
    @actor_user_id bigint,
    @branch_id bigint,
    @doctor_id bigint,
    @service_id bigint,
    @custom_duration_min smallint = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    EXEC dbo.sp_assert_permission @actor_user_id,'MASTER_DATA_MANAGE',@branch_id;
    BEGIN TRY
        BEGIN TRANSACTION;
        IF NOT EXISTS (SELECT 1 FROM dbo.doctor_branch_assignments
                       WHERE doctor_id=@doctor_id AND branch_id=@branch_id AND is_active=1)
            THROW 52991,N'Bác sĩ không thuộc chi nhánh.',1;
        IF EXISTS (SELECT 1 FROM dbo.doctor_services WITH (UPDLOCK,HOLDLOCK)
                   WHERE doctor_id=@doctor_id AND service_id=@service_id)
            UPDATE dbo.doctor_services SET custom_duration_min=@custom_duration_min,is_active=1
            WHERE doctor_id=@doctor_id AND service_id=@service_id;
        ELSE
            INSERT dbo.doctor_services(doctor_id,service_id,custom_duration_min,is_active)
            VALUES(@doctor_id,@service_id,@custom_duration_min,1);
        DECLARE @entity_id varchar(100)=CONCAT(@doctor_id,':',@service_id);
        EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'DOCTOR_SERVICE_ASSIGNED',
             'DOCTOR_SERVICE',@entity_id;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_create_medicine_batch
    @actor_user_id bigint,
    @branch_id bigint,
    @medicine_code varchar(30),
    @generic_name nvarchar(250),
    @brand_name nvarchar(250)=NULL,
    @active_ingredient nvarchar(500),
    @strength nvarchar(100),
    @dosage_form nvarchar(100),
    @route nvarchar(100),
    @base_unit nvarchar(30),
    @current_sale_price decimal(19,2),
    @batch_number nvarchar(80),
    @expiry_date date,
    @purchase_price decimal(19,2),
    @batch_sale_price decimal(19,2),
    @supplier_id bigint=NULL,
    @medicine_id bigint OUTPUT,
    @medicine_batch_id bigint OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    EXEC dbo.sp_assert_permission @actor_user_id,'MASTER_DATA_MANAGE',@branch_id;
    BEGIN TRY
        BEGIN TRANSACTION;
        SELECT @medicine_id=medicine_id FROM dbo.medicines WITH (UPDLOCK,HOLDLOCK)
        WHERE medicine_code=@medicine_code;
        IF @medicine_id IS NULL
        BEGIN
            INSERT dbo.medicines
                (medicine_code,generic_name,brand_name,active_ingredient,strength,dosage_form,
                 route,base_unit,current_sale_price,is_active)
            VALUES
                (@medicine_code,@generic_name,@brand_name,@active_ingredient,@strength,@dosage_form,
                 @route,@base_unit,@current_sale_price,1);
            SET @medicine_id=SCOPE_IDENTITY();
        END
        ELSE IF NOT EXISTS (SELECT 1 FROM dbo.medicines WHERE medicine_id=@medicine_id AND is_active=1)
            THROW 52992,N'Thuốc đã tồn tại nhưng đang ngừng hoạt động.',1;

        IF EXISTS (SELECT 1 FROM dbo.medicine_batches WITH (UPDLOCK,HOLDLOCK)
                   WHERE medicine_id=@medicine_id AND batch_number=@batch_number)
            THROW 52993,N'Số lô đã tồn tại cho thuốc này.',1;
        INSERT dbo.medicine_batches
            (medicine_id,supplier_id,batch_number,expiry_date,purchase_price,sale_price,status)
        VALUES
            (@medicine_id,@supplier_id,@batch_number,@expiry_date,@purchase_price,@batch_sale_price,'AVAILABLE');
        SET @medicine_batch_id=SCOPE_IDENTITY();
        DECLARE @entity_id varchar(100)=CONVERT(varchar(100),@medicine_batch_id);
        DECLARE @audit_json nvarchar(max)=CONCAT(N'{"medicine_id":',@medicine_id,N'}');
        EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'MEDICINE_BATCH_CREATED',
             'MEDICINE_BATCH',@entity_id,NULL,@audit_json;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_auth_record_login_failure
    @user_id bigint,
    @max_failed_attempts smallint = 5,
    @lock_minutes int = 15,
    @locked_until_utc datetime2(3) OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    SET @locked_until_utc = NULL;
    IF @max_failed_attempts NOT BETWEEN 1 AND 20 OR @lock_minutes NOT BETWEEN 1 AND 1440
        THROW 53030, N'Chính sách khóa đăng nhập không hợp lệ.', 1;

    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @failed smallint, @status varchar(20);
        SELECT @failed=failed_login_count, @status=status
        FROM dbo.users WITH (UPDLOCK,HOLDLOCK) WHERE user_id=@user_id AND deleted_at_utc IS NULL;

        IF @status='ACTIVE'
        BEGIN
            SET @failed = @failed + 1;
            IF @failed >= @max_failed_attempts
                SET @locked_until_utc = DATEADD(minute,@lock_minutes,SYSUTCDATETIME());
            UPDATE dbo.users
               SET failed_login_count=@failed,
                   locked_until_utc=COALESCE(@locked_until_utc,locked_until_utc),
                   token_version=IIF(@locked_until_utc IS NULL,token_version,token_version+1),
                   updated_at_utc=SYSUTCDATETIME()
             WHERE user_id=@user_id;
            IF @locked_until_utc IS NOT NULL
                UPDATE dbo.user_sessions
                   SET revoked_at_utc=COALESCE(revoked_at_utc,SYSUTCDATETIME()),
                       revocation_reason=COALESCE(revocation_reason,'ACCOUNT_CHANGED')
                 WHERE user_id=@user_id AND revoked_at_utc IS NULL;
            DECLARE @entity_id varchar(100)=CONVERT(varchar(100),@user_id);
            DECLARE @audit_json nvarchar(max)=CONCAT(N'{"failedCount":',@failed,N',"locked":',
                IIF(@locked_until_utc IS NULL,N'false',N'true'),N'}');
            EXEC dbo.sp_write_audit @actor_user_id=@user_id,@action_code='LOGIN_FAILED',
                @entity_type='USER',@entity_id=@entity_id,@new_values_json=@audit_json;
        END;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_auth_create_session
    @user_id bigint,
    @expected_token_version int,
    @refresh_token_hash binary(32),
    @device_info nvarchar(500)=NULL,
    @ip_address varchar(45)=NULL,
    @expires_at_utc datetime2(3),
    @session_id uniqueidentifier OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    SET @session_id = NEWID();
    IF @expires_at_utc<=SYSUTCDATETIME() THROW 53031,N'Hạn refresh token không hợp lệ.',1;

    BEGIN TRY
        BEGIN TRANSACTION;
        IF NOT EXISTS
        (
            SELECT 1 FROM dbo.users WITH (UPDLOCK,HOLDLOCK)
            WHERE user_id=@user_id AND status='ACTIVE' AND deleted_at_utc IS NULL
              AND token_version=@expected_token_version
              AND (locked_until_utc IS NULL OR locked_until_utc<=SYSUTCDATETIME())
        ) THROW 53032,N'Tài khoản không ở trạng thái cho phép đăng nhập.',1;

        INSERT dbo.user_sessions
            (session_id,user_id,refresh_token_hash,device_info,ip_address,expires_at_utc,token_version_snapshot)
        VALUES
            (@session_id,@user_id,@refresh_token_hash,@device_info,@ip_address,@expires_at_utc,@expected_token_version);
        UPDATE dbo.users SET failed_login_count=0,locked_until_utc=NULL,
            last_login_at_utc=SYSUTCDATETIME(),updated_at_utc=SYSUTCDATETIME()
        WHERE user_id=@user_id;
        DECLARE @entity_id varchar(100)=CONVERT(varchar(100),@session_id);
        EXEC dbo.sp_write_audit @actor_user_id=@user_id,@action_code='LOGIN_SUCCEEDED',
            @entity_type='USER_SESSION',@entity_id=@entity_id;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_auth_rotate_session
    @current_refresh_token_hash binary(32),
    @new_refresh_token_hash binary(32),
    @device_info nvarchar(500)=NULL,
    @ip_address varchar(45)=NULL,
    @expires_at_utc datetime2(3),
    @user_id bigint OUTPUT,
    @token_version int OUTPUT,
    @new_session_id uniqueidentifier OUTPUT,
    @reuse_detected bit OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    SELECT @user_id=NULL,@token_version=NULL,@new_session_id=NULL,@reuse_detected=0;

    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @session_id uniqueidentifier,@session_expires datetime2(3),@revoked datetime2(3),
                @replaced_by uniqueidentifier,@snapshot int,@status varchar(20),@current_version int,
                @locked_until_utc datetime2(3);
        SELECT @session_id=s.session_id,@user_id=s.user_id,@session_expires=s.expires_at_utc,
               @revoked=s.revoked_at_utc,@replaced_by=s.replaced_by_id,@snapshot=s.token_version_snapshot
        FROM dbo.user_sessions s WITH (UPDLOCK,HOLDLOCK)
        WHERE s.refresh_token_hash=@current_refresh_token_hash;

        IF @session_id IS NULL
        BEGIN COMMIT TRANSACTION; RETURN; END;

        SELECT @status=status,@current_version=token_version,@locked_until_utc=locked_until_utc
        FROM dbo.users WITH (UPDLOCK,HOLDLOCK) WHERE user_id=@user_id AND deleted_at_utc IS NULL;
        SET @token_version=@current_version;

        IF @replaced_by IS NOT NULL
        BEGIN
            SET @reuse_detected=1;
            UPDATE dbo.user_sessions SET revoked_at_utc=COALESCE(revoked_at_utc,SYSUTCDATETIME()),
                revocation_reason=COALESCE(revocation_reason,'REUSE_DETECTED')
            WHERE user_id=@user_id AND revoked_at_utc IS NULL;
            UPDATE dbo.users SET token_version=token_version+1,updated_at_utc=SYSUTCDATETIME()
            WHERE user_id=@user_id;
            SET @token_version=@current_version+1;
            DECLARE @reuse_entity_id varchar(100)=CONVERT(varchar(100),@user_id);
            EXEC dbo.sp_write_audit @actor_user_id=@user_id,@action_code='REFRESH_TOKEN_REUSE_DETECTED',
                @entity_type='USER',@entity_id=@reuse_entity_id;
            COMMIT TRANSACTION;
            RETURN;
        END;

        IF @revoked IS NOT NULL OR @session_expires<=SYSUTCDATETIME()
           OR @status IS NULL OR @status<>'ACTIVE'
           OR (@locked_until_utc IS NOT NULL AND @locked_until_utc>SYSUTCDATETIME())
           OR @snapshot<>@current_version OR @expires_at_utc<=SYSUTCDATETIME()
        BEGIN
            UPDATE dbo.user_sessions SET revoked_at_utc=COALESCE(revoked_at_utc,SYSUTCDATETIME()),
                revocation_reason=COALESCE(revocation_reason,IIF(@session_expires<=SYSUTCDATETIME(),'EXPIRED','ACCOUNT_CHANGED'))
            WHERE session_id=@session_id;
            COMMIT TRANSACTION;
            RETURN;
        END;

        SET @new_session_id=NEWID();
        INSERT dbo.user_sessions
            (session_id,user_id,refresh_token_hash,device_info,ip_address,expires_at_utc,token_version_snapshot)
        VALUES
            (@new_session_id,@user_id,@new_refresh_token_hash,@device_info,@ip_address,@expires_at_utc,@current_version);
        UPDATE dbo.user_sessions SET revoked_at_utc=SYSUTCDATETIME(),replaced_by_id=@new_session_id,
            revocation_reason='ROTATED',last_used_at_utc=SYSUTCDATETIME()
        WHERE session_id=@session_id;
        DECLARE @rotate_entity_id varchar(100)=CONVERT(varchar(100),@new_session_id);
        EXEC dbo.sp_write_audit @actor_user_id=@user_id,@action_code='REFRESH_TOKEN_ROTATED',
            @entity_type='USER_SESSION',@entity_id=@rotate_entity_id;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_auth_revoke_session
    @refresh_token_hash binary(32),
    @reason varchar(30)='LOGOUT'
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF @reason NOT IN ('LOGOUT','ACCOUNT_CHANGED') THROW 53033,N'Lý do thu hồi session không hợp lệ.',1;
    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @user_id bigint,@session_id uniqueidentifier;
        SELECT @user_id=user_id,@session_id=session_id FROM dbo.user_sessions WITH (UPDLOCK,HOLDLOCK)
        WHERE refresh_token_hash=@refresh_token_hash;
        UPDATE dbo.user_sessions SET revoked_at_utc=COALESCE(revoked_at_utc,SYSUTCDATETIME()),
            revocation_reason=COALESCE(revocation_reason,@reason),last_used_at_utc=SYSUTCDATETIME()
        WHERE session_id=@session_id;
        IF @session_id IS NOT NULL
        BEGIN
            DECLARE @entity_id varchar(100)=CONVERT(varchar(100),@session_id);
            EXEC dbo.sp_write_audit @actor_user_id=@user_id,@action_code='SESSION_REVOKED',
                @entity_type='USER_SESSION',@entity_id=@entity_id;
        END;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_auth_revoke_all_sessions
    @actor_user_id bigint
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    EXEC dbo.sp_assert_actor @actor_user_id;
    BEGIN TRY
        BEGIN TRANSACTION;
        IF NOT EXISTS (SELECT 1 FROM dbo.users WITH (UPDLOCK,HOLDLOCK) WHERE user_id=@actor_user_id AND deleted_at_utc IS NULL)
            THROW 53034,N'Tài khoản không tồn tại.',1;
        UPDATE dbo.user_sessions SET revoked_at_utc=COALESCE(revoked_at_utc,SYSUTCDATETIME()),
            revocation_reason=COALESCE(revocation_reason,'LOGOUT_ALL')
        WHERE user_id=@actor_user_id AND revoked_at_utc IS NULL;
        UPDATE dbo.users SET token_version=token_version+1,updated_at_utc=SYSUTCDATETIME()
        WHERE user_id=@actor_user_id;
        DECLARE @entity_id varchar(100)=CONVERT(varchar(100),@actor_user_id);
        EXEC dbo.sp_write_audit @actor_user_id=@actor_user_id,@action_code='ALL_SESSIONS_REVOKED',
            @entity_type='USER',@entity_id=@entity_id;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_auth_create_password_reset
    @user_id bigint,
    @token_hash binary(32),
    @requested_ip varchar(45)=NULL,
    @expires_at_utc datetime2(3),
    @max_requests_per_hour smallint=3,
    @created bit OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    SET @created=0;
    IF @expires_at_utc<=SYSUTCDATETIME() OR @max_requests_per_hour NOT BETWEEN 1 AND 20
        THROW 53060,N'Chính sách khôi phục mật khẩu không hợp lệ.',1;

    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @status varchar(20),@lock_result int,@resource nvarchar(255)=CONCAT(N'security:password:',@user_id);
        EXEC @lock_result=sys.sp_getapplock @Resource=@resource,@LockMode='Exclusive',
             @LockOwner='Transaction',@LockTimeout=10000;
        IF @lock_result<0 THROW 53059,N'Không thể khóa tài nguyên bảo mật tài khoản.',1;
        SELECT @status=status FROM dbo.users WITH (UPDLOCK,HOLDLOCK)
        WHERE user_id=@user_id AND deleted_at_utc IS NULL;
        IF @status IS NULL OR @status NOT IN ('ACTIVE','LOCKED')
        BEGIN COMMIT TRANSACTION; RETURN; END;
        IF (SELECT COUNT_BIG(*) FROM dbo.password_reset_challenges WITH (UPDLOCK,HOLDLOCK)
            WHERE user_id=@user_id AND created_at_utc>DATEADD(hour,-1,SYSUTCDATETIME())
              AND ISNULL(revocation_reason,'')<>'DELIVERY_FAILED')>=@max_requests_per_hour
        BEGIN COMMIT TRANSACTION; RETURN; END;

        UPDATE dbo.password_reset_challenges
           SET revoked_at_utc=SYSUTCDATETIME(),revocation_reason='REQUEST_REPLACED'
         WHERE user_id=@user_id AND consumed_at_utc IS NULL AND revoked_at_utc IS NULL
           AND expires_at_utc>SYSUTCDATETIME();
        INSERT dbo.password_reset_challenges(user_id,token_hash,requested_ip,expires_at_utc)
        VALUES(@user_id,@token_hash,@requested_ip,@expires_at_utc);
        SET @created=1;
        DECLARE @entity_id varchar(100)=CONVERT(varchar(100),@user_id);
        EXEC dbo.sp_write_audit @actor_user_id=@user_id,@action_code='PASSWORD_RESET_REQUESTED',
            @entity_type='USER',@entity_id=@entity_id;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_auth_cancel_password_reset
    @token_hash binary(32)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @user_id bigint;
        SELECT @user_id=user_id FROM dbo.password_reset_challenges WITH (UPDLOCK,HOLDLOCK)
        WHERE token_hash=@token_hash AND consumed_at_utc IS NULL AND revoked_at_utc IS NULL;
        UPDATE dbo.password_reset_challenges
           SET revoked_at_utc=SYSUTCDATETIME(),revocation_reason='DELIVERY_FAILED'
         WHERE token_hash=@token_hash AND consumed_at_utc IS NULL AND revoked_at_utc IS NULL;
        IF @user_id IS NOT NULL
        BEGIN
            DECLARE @entity_id varchar(100)=CONVERT(varchar(100),@user_id);
            EXEC dbo.sp_write_audit @actor_user_id=@user_id,@action_code='PASSWORD_RESET_DELIVERY_FAILED',
                @entity_type='USER',@entity_id=@entity_id;
        END;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_auth_consume_password_reset
    @token_hash binary(32),
    @new_password_hash varchar(255),
    @succeeded bit OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    SET @succeeded=0;
    IF LEN(@new_password_hash)<40
        THROW 53061,N'new_password_hash phải là hash mạnh do backend tạo.',1;
    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @challenge_id uniqueidentifier,@user_id bigint,@status varchar(20),
                @lock_result int,@resource nvarchar(255);
        SELECT @user_id=user_id FROM dbo.password_reset_challenges
        WHERE token_hash=@token_hash AND consumed_at_utc IS NULL AND revoked_at_utc IS NULL
          AND expires_at_utc>SYSUTCDATETIME();
        IF @user_id IS NULL
        BEGIN COMMIT TRANSACTION; RETURN; END;
        SET @resource=CONCAT(N'security:password:',@user_id);
        EXEC @lock_result=sys.sp_getapplock @Resource=@resource,@LockMode='Exclusive',
             @LockOwner='Transaction',@LockTimeout=10000;
        IF @lock_result<0 THROW 53059,N'Không thể khóa tài nguyên bảo mật tài khoản.',1;
        SELECT @challenge_id=password_reset_challenge_id,@user_id=user_id
        FROM dbo.password_reset_challenges WITH (UPDLOCK,HOLDLOCK)
        WHERE token_hash=@token_hash AND consumed_at_utc IS NULL AND revoked_at_utc IS NULL
          AND expires_at_utc>SYSUTCDATETIME();
        IF @challenge_id IS NULL
        BEGIN COMMIT TRANSACTION; RETURN; END;
        SELECT @status=status FROM dbo.users WITH (UPDLOCK,HOLDLOCK)
        WHERE user_id=@user_id AND deleted_at_utc IS NULL;
        IF @status IS NULL OR @status NOT IN ('ACTIVE','LOCKED')
        BEGIN
            UPDATE dbo.password_reset_challenges SET revoked_at_utc=SYSUTCDATETIME(),
                revocation_reason='PASSWORD_CHANGED' WHERE password_reset_challenge_id=@challenge_id;
            COMMIT TRANSACTION;
            RETURN;
        END;

        UPDATE dbo.password_reset_challenges SET consumed_at_utc=SYSUTCDATETIME()
        WHERE password_reset_challenge_id=@challenge_id;
        UPDATE dbo.password_reset_challenges SET revoked_at_utc=SYSUTCDATETIME(),
            revocation_reason='PASSWORD_CHANGED'
        WHERE user_id=@user_id AND password_reset_challenge_id<>@challenge_id
          AND consumed_at_utc IS NULL AND revoked_at_utc IS NULL;
        UPDATE dbo.users SET password_hash=@new_password_hash,password_changed_utc=SYSUTCDATETIME(),
            status=IIF(status='LOCKED','ACTIVE',status),failed_login_count=0,locked_until_utc=NULL,
            token_version=token_version+1,updated_at_utc=SYSUTCDATETIME()
        WHERE user_id=@user_id;
        UPDATE dbo.user_sessions SET revoked_at_utc=COALESCE(revoked_at_utc,SYSUTCDATETIME()),
            revocation_reason=COALESCE(revocation_reason,'ACCOUNT_CHANGED')
        WHERE user_id=@user_id AND revoked_at_utc IS NULL;
        SET @succeeded=1;
        DECLARE @entity_id varchar(100)=CONVERT(varchar(100),@user_id);
        EXEC dbo.sp_write_audit @actor_user_id=@user_id,@action_code='PASSWORD_RESET_COMPLETED',
            @entity_type='USER',@entity_id=@entity_id;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_auth_change_password
    @actor_user_id bigint,
    @expected_password_hash varchar(255),
    @new_password_hash varchar(255)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    EXEC dbo.sp_assert_actor @actor_user_id;
    IF LEN(@new_password_hash)<40
        THROW 53061,N'new_password_hash phải là hash mạnh do backend tạo.',1;
    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @lock_result int,@resource nvarchar(255)=CONCAT(N'security:password:',@actor_user_id);
        EXEC @lock_result=sys.sp_getapplock @Resource=@resource,@LockMode='Exclusive',
             @LockOwner='Transaction',@LockTimeout=10000;
        IF @lock_result<0 THROW 53059,N'Không thể khóa tài nguyên bảo mật tài khoản.',1;
        UPDATE dbo.users WITH (UPDLOCK)
           SET password_hash=@new_password_hash,password_changed_utc=SYSUTCDATETIME(),
               failed_login_count=0,locked_until_utc=NULL,token_version=token_version+1,
               updated_at_utc=SYSUTCDATETIME()
         WHERE user_id=@actor_user_id AND password_hash=@expected_password_hash
           AND status='ACTIVE' AND deleted_at_utc IS NULL;
        IF @@ROWCOUNT=0 THROW 53062,N'Mật khẩu hiện tại đã thay đổi hoặc tài khoản không khả dụng.',1;
        UPDATE dbo.password_reset_challenges SET revoked_at_utc=SYSUTCDATETIME(),
            revocation_reason='PASSWORD_CHANGED'
        WHERE user_id=@actor_user_id AND consumed_at_utc IS NULL AND revoked_at_utc IS NULL;
        UPDATE dbo.user_sessions SET revoked_at_utc=COALESCE(revoked_at_utc,SYSUTCDATETIME()),
            revocation_reason=COALESCE(revocation_reason,'ACCOUNT_CHANGED')
        WHERE user_id=@actor_user_id AND revoked_at_utc IS NULL;
        DECLARE @entity_id varchar(100)=CONVERT(varchar(100),@actor_user_id);
        EXEC dbo.sp_write_audit @actor_user_id=@actor_user_id,@action_code='PASSWORD_CHANGED',
            @entity_type='USER',@entity_id=@entity_id;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_auth_create_patient_registration
    @registration_challenge_id uniqueidentifier,
    @idempotency_key uniqueidentifier,
    @request_hash binary(32),
    @branch_id bigint,
    @username nvarchar(80),
    @contact_channel varchar(10),
    @contact_value varchar(254),
    @contact_normalized varchar(254),
    @password_hash varchar(255),
    @full_name nvarchar(200),
    @date_of_birth date,
    @gender varchar(10),
    @otp_hash binary(32),
    @requested_ip varchar(45)=NULL,
    @expires_at_utc datetime2(3),
    @max_attempts smallint=5,
    @max_requests_per_hour smallint=3,
    @effective_challenge_id uniqueidentifier OUTPUT,
    @created bit OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    SET @created=0;
    SET @effective_challenge_id=@registration_challenge_id;
    DECLARE @expected_contact varchar(254)=CASE WHEN @contact_channel='EMAIL'
        THEN LOWER(LTRIM(RTRIM(@contact_value)))
        WHEN @contact_channel='SMS'
        THEN REPLACE(REPLACE(REPLACE(LTRIM(RTRIM(@contact_value)),' ',''),'-',''),'.','') END;
    IF @expected_contact IS NULL OR @expected_contact<>@contact_normalized
       OR LEN(@password_hash)<40 OR LEN(LTRIM(RTRIM(@full_name)))<2
       OR @date_of_birth>CONVERT(date,SYSUTCDATETIME())
       OR @gender NOT IN ('MALE','FEMALE','OTHER')
       OR @expires_at_utc<=SYSUTCDATETIME()
       OR @max_attempts NOT BETWEEN 1 AND 10 OR @max_requests_per_hour NOT BETWEEN 1 AND 20
        THROW 53070,N'Chính sách hoặc dữ liệu đăng ký bệnh nhân không hợp lệ.',1;

    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @lock_result int,@existing_challenge_id uniqueidentifier,@existing_hash binary(32),
                @resource nvarchar(255);
        SET @resource=CONCAT(N'patient-registration:idempotency:',CONVERT(varchar(36),@idempotency_key));
        EXEC @lock_result=sys.sp_getapplock
            @Resource=@resource,
            @LockMode='Exclusive',@LockOwner='Transaction',@LockTimeout=10000;
        IF @lock_result<0 THROW 53059,N'Không thể khóa tài nguyên đăng ký bệnh nhân.',1;
        SELECT @existing_challenge_id=registration_challenge_id,@existing_hash=request_hash
        FROM dbo.patient_registration_challenges WITH (UPDLOCK,HOLDLOCK)
        WHERE idempotency_key=@idempotency_key;
        IF @existing_challenge_id IS NOT NULL
        BEGIN
            IF @existing_hash<>@request_hash
                THROW 53073,N'Idempotency-Key đã được dùng với nội dung khác.',1;
            SET @effective_challenge_id=@existing_challenge_id;
            COMMIT TRANSACTION;
            RETURN;
        END;

        SET @resource=CONCAT(N'patient-registration:contact:',@contact_channel,N':',@contact_normalized);
        EXEC @lock_result=sys.sp_getapplock
            @Resource=@resource,
            @LockMode='Exclusive',@LockOwner='Transaction',@LockTimeout=10000;
        IF @lock_result<0 THROW 53059,N'Không thể khóa tài nguyên đăng ký bệnh nhân.',1;
        IF NOT EXISTS(SELECT 1 FROM dbo.branches WHERE branch_id=@branch_id AND is_active=1)
            THROW 53071,N'Chi nhánh đăng ký không khả dụng.',1;
        IF (SELECT COUNT_BIG(*) FROM dbo.patient_registration_challenges WITH (UPDLOCK,HOLDLOCK)
            WHERE contact_channel=@contact_channel AND contact_normalized=@contact_normalized
              AND created_at_utc>DATEADD(hour,-1,SYSUTCDATETIME())
              AND ISNULL(revocation_reason,'')<>'DELIVERY_FAILED')>=@max_requests_per_hour
        BEGIN COMMIT TRANSACTION; RETURN; END;
        IF EXISTS
        (
            SELECT 1 FROM dbo.users
            WHERE deleted_at_utc IS NULL AND
              ((@contact_channel='EMAIL' AND email_normalized=@contact_normalized)
               OR (@contact_channel='SMS' AND phone_normalized=@contact_normalized))
        )
        BEGIN
            INSERT dbo.patient_registration_challenges
                (registration_challenge_id,idempotency_key,request_hash,branch_id,username,
                 contact_channel,contact_value,contact_normalized,password_hash,full_name,
                 date_of_birth,gender,otp_hash,attempt_count,max_attempts,requested_ip,
                 expires_at_utc,revoked_at_utc,revocation_reason)
            VALUES
                (@registration_challenge_id,@idempotency_key,@request_hash,@branch_id,@username,
                 @contact_channel,@contact_value,@contact_normalized,@password_hash,LTRIM(RTRIM(@full_name)),
                 @date_of_birth,@gender,CONVERT(binary(32),0x00),0,@max_attempts,@requested_ip,
                 @expires_at_utc,SYSUTCDATETIME(),'CONTACT_UNAVAILABLE');
            COMMIT TRANSACTION;
            RETURN;
        END;
        UPDATE dbo.patient_registration_challenges
           SET revoked_at_utc=SYSUTCDATETIME(),revocation_reason='REQUEST_REPLACED',
               otp_hash=CONVERT(binary(32),0x00)
         WHERE contact_channel=@contact_channel AND contact_normalized=@contact_normalized
           AND consumed_at_utc IS NULL AND revoked_at_utc IS NULL;
        INSERT dbo.patient_registration_challenges
            (registration_challenge_id,idempotency_key,request_hash,branch_id,username,
             contact_channel,contact_value,contact_normalized,password_hash,full_name,
             date_of_birth,gender,otp_hash,attempt_count,max_attempts,requested_ip,expires_at_utc)
        VALUES
            (@registration_challenge_id,@idempotency_key,@request_hash,@branch_id,@username,
             @contact_channel,@contact_value,@contact_normalized,@password_hash,LTRIM(RTRIM(@full_name)),
             @date_of_birth,@gender,@otp_hash,0,@max_attempts,@requested_ip,@expires_at_utc);
        SET @created=1;
        DECLARE @entity_id varchar(100)=CONVERT(varchar(100),@registration_challenge_id);
        EXEC dbo.sp_write_audit @action_code='PATIENT_REGISTRATION_REQUESTED',
            @entity_type='REGISTRATION_CHALLENGE',@entity_id=@entity_id;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_auth_cancel_patient_registration
    @registration_challenge_id uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    BEGIN TRY
        BEGIN TRANSACTION;
        UPDATE dbo.patient_registration_challenges WITH (UPDLOCK,HOLDLOCK)
           SET revoked_at_utc=SYSUTCDATETIME(),revocation_reason='DELIVERY_FAILED',
               otp_hash=CONVERT(binary(32),0x00)
         WHERE registration_challenge_id=@registration_challenge_id
           AND consumed_at_utc IS NULL AND revoked_at_utc IS NULL;
        IF @@ROWCOUNT=1
        BEGIN
            DECLARE @entity_id varchar(100)=CONVERT(varchar(100),@registration_challenge_id);
            EXEC dbo.sp_write_audit @action_code='PATIENT_REGISTRATION_DELIVERY_FAILED',
                @entity_type='REGISTRATION_CHALLENGE',@entity_id=@entity_id;
        END;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_auth_verify_patient_registration
    @registration_challenge_id uniqueidentifier,
    @otp_hash binary(32),
    @succeeded bit OUTPUT,
    @user_id bigint OUTPUT,
    @patient_public_id uniqueidentifier OUTPUT,
    @patient_code varchar(30) OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    SET @succeeded=0;
    SET @user_id=NULL;
    SET @patient_public_id=NULL;
    SET @patient_code=NULL;
    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @contact_channel varchar(10),@contact_value varchar(254),@contact_normalized varchar(254),
                @branch_id bigint,@username nvarchar(80),@password_hash varchar(255),
                @full_name nvarchar(200),@date_of_birth date,@gender varchar(10),
                @stored_otp_hash binary(32),@attempt_count smallint,@max_attempts smallint,
                @expires_at_utc datetime2(3),@consumed_at_utc datetime2(3),@revoked_at_utc datetime2(3),
                @lock_result int,@resource nvarchar(255);
        SELECT @contact_channel=contact_channel,@contact_normalized=contact_normalized
        FROM dbo.patient_registration_challenges WHERE registration_challenge_id=@registration_challenge_id;
        IF @contact_channel IS NULL BEGIN COMMIT TRANSACTION; RETURN; END;
        SET @resource=CONCAT(N'patient-registration:contact:',@contact_channel,N':',@contact_normalized);
        EXEC @lock_result=sys.sp_getapplock
            @Resource=@resource,
            @LockMode='Exclusive',@LockOwner='Transaction',@LockTimeout=10000;
        IF @lock_result<0 THROW 53059,N'Không thể khóa tài nguyên đăng ký bệnh nhân.',1;
        SELECT @contact_channel=contact_channel,@contact_value=contact_value,
               @contact_normalized=contact_normalized,@branch_id=branch_id,@username=username,
               @password_hash=password_hash,@full_name=full_name,@date_of_birth=date_of_birth,
               @gender=gender,@stored_otp_hash=otp_hash,@attempt_count=attempt_count,
               @max_attempts=max_attempts,@expires_at_utc=expires_at_utc,
               @consumed_at_utc=consumed_at_utc,@revoked_at_utc=revoked_at_utc
        FROM dbo.patient_registration_challenges WITH (UPDLOCK,HOLDLOCK)
        WHERE registration_challenge_id=@registration_challenge_id;
        IF @consumed_at_utc IS NOT NULL OR @revoked_at_utc IS NOT NULL
        BEGIN COMMIT TRANSACTION; RETURN; END;
        IF @expires_at_utc<=SYSUTCDATETIME()
        BEGIN
            UPDATE dbo.patient_registration_challenges SET revoked_at_utc=SYSUTCDATETIME(),
                revocation_reason='EXPIRED',otp_hash=CONVERT(binary(32),0x00)
            WHERE registration_challenge_id=@registration_challenge_id;
            COMMIT TRANSACTION;
            RETURN;
        END;
        IF @stored_otp_hash<>@otp_hash
        BEGIN
            SET @attempt_count=@attempt_count+1;
            UPDATE dbo.patient_registration_challenges
               SET attempt_count=@attempt_count,
                   revoked_at_utc=CASE WHEN @attempt_count>=@max_attempts THEN SYSUTCDATETIME() ELSE NULL END,
                   revocation_reason=CASE WHEN @attempt_count>=@max_attempts THEN 'TOO_MANY_ATTEMPTS' ELSE NULL END,
                   otp_hash=CASE WHEN @attempt_count>=@max_attempts THEN CONVERT(binary(32),0x00) ELSE otp_hash END
             WHERE registration_challenge_id=@registration_challenge_id;
            COMMIT TRANSACTION;
            RETURN;
        END;
        IF EXISTS
        (
            SELECT 1 FROM dbo.users WITH (UPDLOCK,HOLDLOCK)
            WHERE deleted_at_utc IS NULL AND
              ((@contact_channel='EMAIL' AND email_normalized=@contact_normalized)
               OR (@contact_channel='SMS' AND phone_normalized=@contact_normalized))
        )
        BEGIN
            UPDATE dbo.patient_registration_challenges SET revoked_at_utc=SYSUTCDATETIME(),
                revocation_reason='CONTACT_UNAVAILABLE',otp_hash=CONVERT(binary(32),0x00)
            WHERE registration_challenge_id=@registration_challenge_id;
            COMMIT TRANSACTION;
            RETURN;
        END;

        DECLARE @role_id bigint=(SELECT role_id FROM dbo.roles WHERE role_code='PATIENT' AND is_active=1);
        IF @role_id IS NULL THROW 53072,N'Role PATIENT chưa được cấu hình.',1;
        INSERT dbo.users(username,email,phone,password_hash,display_name,status)
        VALUES(@username,CASE WHEN @contact_channel='EMAIL' THEN @contact_value END,
               CASE WHEN @contact_channel='SMS' THEN @contact_value END,
               @password_hash,@full_name,'ACTIVE');
        SET @user_id=SCOPE_IDENTITY();
        INSERT dbo.user_roles(user_id,role_id,branch_id,granted_by_user_id,is_active)
        VALUES(@user_id,@role_id,NULL,@user_id,1);

        DECLARE @business_date date;
        EXEC dbo.sp_get_branch_business_date @branch_id,NULL,@business_date OUTPUT;
        EXEC dbo.sp_next_document_number @branch_id,'PATIENT',@business_date,'BN',@patient_code OUTPUT;
        INSERT dbo.patients(patient_code,registration_branch_id,full_name,date_of_birth,gender,phone,email,created_by_user_id)
        VALUES(@patient_code,@branch_id,@full_name,@date_of_birth,@gender,
               CASE WHEN @contact_channel='SMS' THEN @contact_value END,
               CASE WHEN @contact_channel='EMAIL' THEN @contact_value END,@user_id);
        DECLARE @patient_id bigint=SCOPE_IDENTITY();
        SELECT @patient_public_id=public_id FROM dbo.patients WHERE patient_id=@patient_id;
        INSERT dbo.user_patient_access
            (user_id,patient_id,relationship_type,status,is_booking_allowed,
             verified_by_user_id,verified_branch_id,verified_at_utc)
        VALUES(@user_id,@patient_id,'SELF','ACTIVE',1,@user_id,@branch_id,SYSUTCDATETIME());
        UPDATE dbo.patient_registration_challenges
           SET consumed_at_utc=SYSUTCDATETIME(),otp_hash=CONVERT(binary(32),0x00)
         WHERE registration_challenge_id=@registration_challenge_id;
        SET @succeeded=1;
        DECLARE @entity_id varchar(100)=CONVERT(varchar(100),@patient_public_id);
        DECLARE @audit_json nvarchar(max)=N'{"relationship":"SELF","bookingAllowed":true}';
        EXEC dbo.sp_write_audit @actor_user_id=@user_id,@branch_id=@branch_id,
            @action_code='PATIENT_SELF_REGISTERED',@entity_type='PATIENT',
            @entity_id=@entity_id,@new_values_json=@audit_json;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_auth_request_patient_link
    @actor_user_id bigint,
    @branch_id bigint,
    @patient_code varchar(30),
    @date_of_birth date,
    @relationship_type varchar(20),
    @request_note nvarchar(500) = NULL,
    @idempotency_key uniqueidentifier,
    @request_hash binary(32),
    @expires_at_utc datetime2(3),
    @max_requests_per_day smallint = 5,
    @request_public_id uniqueidentifier OUTPUT,
    @created bit OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    SET @request_public_id=NULL;
    SET @created=0;

    EXEC dbo.sp_assert_permission @actor_user_id,'APPOINTMENTS_SELF',@branch_id;
    IF NOT EXISTS
    (
        SELECT 1 FROM dbo.user_roles ur
        JOIN dbo.roles role ON role.role_id=ur.role_id AND role.role_code='PATIENT' AND role.is_active=1
        WHERE ur.user_id=@actor_user_id AND ur.is_active=1
          AND ur.valid_from_utc<=SYSUTCDATETIME()
          AND (ur.valid_to_utc IS NULL OR ur.valid_to_utc>SYSUTCDATETIME())
    ) THROW 51002,N'Chức năng chỉ dành cho tài khoản bệnh nhân.',1;
    IF NOT EXISTS (SELECT 1 FROM dbo.branches WHERE branch_id=@branch_id AND is_active=1)
        THROW 53500,N'Chi nhánh tiếp nhận yêu cầu không hợp lệ.',1;
    IF NULLIF(LTRIM(RTRIM(@patient_code)),'') IS NULL OR @date_of_birth IS NULL
        THROW 53501,N'Mã bệnh nhân và ngày sinh là bắt buộc.',1;
    IF @relationship_type NOT IN ('SELF','CHILD','SPOUSE','PARENT','GUARDIAN','OTHER')
        THROW 53502,N'Quan hệ với bệnh nhân không hợp lệ.',1;
    IF @relationship_type<>'SELF' AND LEN(LTRIM(RTRIM(COALESCE(@request_note,N''))))<3
        THROW 53503,N'Yêu cầu liên kết người thân phải có ghi chú xác minh.',1;
    IF @expires_at_utc<=DATEADD(MINUTE,5,SYSUTCDATETIME())
        THROW 53504,N'Thời hạn yêu cầu liên kết không hợp lệ.',1;
    IF @max_requests_per_day NOT BETWEEN 1 AND 20
        THROW 53523,N'Giới hạn yêu cầu liên kết không hợp lệ.',1;

    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @lock_result int,@lock_resource nvarchar(255)=CONCAT(N'patient-link-request:user:',@actor_user_id);
        EXEC @lock_result=sys.sp_getapplock
            @Resource=@lock_resource,
            @LockMode='Exclusive',@LockOwner='Transaction',@LockTimeout=10000;
        IF @lock_result<0 THROW 53505,N'Không thể khóa luồng yêu cầu liên kết.',1;

        DECLARE @existing_hash binary(32);
        SELECT @request_public_id=public_id,@existing_hash=request_hash
        FROM dbo.patient_access_requests WITH (UPDLOCK,HOLDLOCK)
        WHERE requester_user_id=@actor_user_id AND idempotency_key=@idempotency_key;
        IF @request_public_id IS NOT NULL
        BEGIN
            IF @existing_hash<>@request_hash
                THROW 53506,N'Idempotency key đã được dùng cho nội dung khác.',1;
            COMMIT TRANSACTION;
            RETURN;
        END;

        IF (SELECT COUNT_BIG(*) FROM dbo.patient_access_requests WITH (UPDLOCK,HOLDLOCK)
            WHERE requester_user_id=@actor_user_id
              AND created_at_utc>=DATEADD(HOUR,-24,SYSUTCDATETIME()))>=@max_requests_per_day
            THROW 53507,N'Đã vượt giới hạn yêu cầu liên kết trong ngày.',1;

        DECLARE @normalized_code varchar(30)=UPPER(LTRIM(RTRIM(@patient_code))),@patient_id bigint;
        SELECT @patient_id=patient_id
        FROM dbo.v_auth_patient_reference_v1
        WHERE patient_code=@normalized_code AND date_of_birth=@date_of_birth AND status='ACTIVE';

        DECLARE @visible_chars int=IIF(LEN(@normalized_code)>4,4,LEN(@normalized_code));
        DECLARE @patient_reference_mask varchar(30)=CONCAT(
            REPLICATE('*',LEN(@normalized_code)-@visible_chars),RIGHT(@normalized_code,@visible_chars));
        SET @request_public_id=NEWID();
        INSERT dbo.patient_access_requests
            (public_id,requester_user_id,branch_id,patient_id,patient_reference_mask,
             relationship_type,request_note,idempotency_key,request_hash,expires_at_utc)
        VALUES
            (@request_public_id,@actor_user_id,@branch_id,@patient_id,@patient_reference_mask,
             @relationship_type,NULLIF(LTRIM(RTRIM(@request_note)),N''),@idempotency_key,
             @request_hash,@expires_at_utc);
        SET @created=1;

        DECLARE @request_entity_id varchar(100)=CONVERT(varchar(36),@request_public_id);
        DECLARE @request_audit_json nvarchar(max)=CONCAT(
            N'{"relationship":"',@relationship_type,N'","branchId":',@branch_id,N'}');
        EXEC dbo.sp_write_audit @actor_user_id=@actor_user_id,@branch_id=@branch_id,
            @action_code='PATIENT_LINK_REQUESTED',@entity_type='PATIENT_ACCESS_REQUEST',
            @entity_id=@request_entity_id,@new_values_json=@request_audit_json;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_auth_get_patient_access
    @actor_user_id bigint
AS
BEGIN
    SET NOCOUNT ON;
    EXEC dbo.sp_assert_permission @actor_user_id,'APPOINTMENTS_SELF',NULL;
    IF NOT EXISTS
    (
        SELECT 1 FROM dbo.user_roles ur
        JOIN dbo.roles role ON role.role_id=ur.role_id AND role.role_code='PATIENT' AND role.is_active=1
        WHERE ur.user_id=@actor_user_id AND ur.is_active=1
          AND ur.valid_from_utc<=SYSUTCDATETIME()
          AND (ur.valid_to_utc IS NULL OR ur.valid_to_utc>SYSUTCDATETIME())
    ) THROW 51002,N'Chức năng chỉ dành cho tài khoản bệnh nhân.',1;

    SELECT
        CONVERT(varchar(36),a.public_id) AS public_id,
        CONVERT(varchar(36),p.public_id) AS patient_public_id,
        p.patient_code,p.full_name,p.date_of_birth,a.relationship_type,a.status,
        a.is_booking_allowed,
        CONVERT(varchar(20),IIF(a.user_id=@actor_user_id,'OWN','DELEGATED')) AS access_kind,
        CONVERT(varchar(36),u.public_id) AS linked_user_public_id,
        u.display_name AS linked_user_display_name,
        CONVERT(varchar(36),b.public_id) AS verified_branch_public_id,
        b.branch_name AS verified_branch_name,
        a.verified_at_utc,
        CONVERT(bit,IIF(a.relationship_type<>'SELF' AND
          (a.user_id=@actor_user_id OR EXISTS
          (SELECT 1 FROM dbo.user_patient_access owner_access
           WHERE owner_access.user_id=@actor_user_id AND owner_access.patient_id=a.patient_id
             AND owner_access.relationship_type='SELF' AND owner_access.status='ACTIVE')),1,0)) AS can_revoke,
        a.row_ver
    FROM dbo.user_patient_access a
    JOIN dbo.v_auth_patient_reference_v1 p ON p.patient_id=a.patient_id AND p.status='ACTIVE'
    JOIN dbo.users u ON u.user_id=a.user_id AND u.deleted_at_utc IS NULL
    LEFT JOIN dbo.branches b ON b.branch_id=a.verified_branch_id
    WHERE a.status='ACTIVE' AND
      (a.user_id=@actor_user_id OR EXISTS
       (SELECT 1 FROM dbo.user_patient_access owner_access
        WHERE owner_access.user_id=@actor_user_id AND owner_access.patient_id=a.patient_id
          AND owner_access.relationship_type='SELF' AND owner_access.status='ACTIVE'))
    ORDER BY IIF(a.user_id=@actor_user_id,0,1),p.full_name,u.display_name;

    SELECT
        CONVERT(varchar(36),r.public_id) AS public_id,
        CONVERT(varchar(36),b.public_id) AS branch_public_id,b.branch_code,b.branch_name,
        r.patient_reference_mask,r.relationship_type,r.request_note,
        CONVERT(varchar(20),CASE WHEN r.status='PENDING' AND r.expires_at_utc<=SYSUTCDATETIME()
            THEN 'EXPIRED' ELSE r.status END) AS status,
        r.decision_reason,r.created_at_utc,r.expires_at_utc,r.decided_at_utc,
        CONVERT(varchar(36),p.public_id) AS patient_public_id,p.patient_code,p.full_name,
        r.row_ver
    FROM dbo.patient_access_requests r
    JOIN dbo.branches b ON b.branch_id=r.branch_id
    LEFT JOIN dbo.v_auth_patient_reference_v1 p ON p.patient_id=r.patient_id AND r.status='APPROVED'
    WHERE r.requester_user_id=@actor_user_id
    ORDER BY r.created_at_utc DESC;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_auth_cancel_patient_link_request
    @actor_user_id bigint,
    @request_public_id uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    EXEC dbo.sp_assert_permission @actor_user_id,'APPOINTMENTS_SELF',NULL;
    IF NOT EXISTS
    (
        SELECT 1 FROM dbo.user_roles ur
        JOIN dbo.roles role ON role.role_id=ur.role_id AND role.role_code='PATIENT' AND role.is_active=1
        WHERE ur.user_id=@actor_user_id AND ur.is_active=1
          AND ur.valid_from_utc<=SYSUTCDATETIME()
          AND (ur.valid_to_utc IS NULL OR ur.valid_to_utc>SYSUTCDATETIME())
    ) THROW 51002,N'Chức năng chỉ dành cho tài khoản bệnh nhân.',1;
    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @request_id bigint,@status varchar(20),@branch_id bigint;
        SELECT @request_id=patient_access_request_id,@status=status,@branch_id=branch_id
        FROM dbo.patient_access_requests WITH (UPDLOCK,HOLDLOCK)
        WHERE public_id=@request_public_id AND requester_user_id=@actor_user_id;
        IF @request_id IS NULL THROW 53508,N'Không tìm thấy yêu cầu liên kết.',1;
        IF @status='CANCELLED' BEGIN COMMIT TRANSACTION; RETURN; END;
        IF @status<>'PENDING' THROW 53509,N'Yêu cầu đã được xử lý nên không thể hủy.',1;
        UPDATE dbo.patient_access_requests
           SET status='CANCELLED',cancelled_at_utc=SYSUTCDATETIME()
         WHERE patient_access_request_id=@request_id;
        DECLARE @entity_id varchar(100)=CONVERT(varchar(36),@request_public_id);
        EXEC dbo.sp_write_audit @actor_user_id=@actor_user_id,@branch_id=@branch_id,
            @action_code='PATIENT_LINK_REQUEST_CANCELLED',@entity_type='PATIENT_ACCESS_REQUEST',
            @entity_id=@entity_id,@new_values_json=N'{"status":"CANCELLED"}';
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_auth_decide_patient_link_request
    @actor_user_id bigint,
    @request_public_id uniqueidentifier,
    @decision varchar(10),
    @reason nvarchar(500),
    @expected_row_ver binary(8),
    @link_public_id uniqueidentifier OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    SET @link_public_id=NULL;
    IF @decision NOT IN ('APPROVED','REJECTED')
        THROW 53510,N'Quyết định yêu cầu liên kết không hợp lệ.',1;
    IF LEN(LTRIM(RTRIM(COALESCE(@reason,N''))))<3
        THROW 53511,N'Bắt buộc nhập căn cứ duyệt hoặc lý do từ chối.',1;

    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @request_id bigint,@requester_user_id bigint,@branch_id bigint,@patient_id bigint,
                @relationship_type varchar(20),@status varchar(20),@expires_at_utc datetime2(3),
                @actual_row_ver binary(8);
        SELECT @request_id=patient_access_request_id,@requester_user_id=requester_user_id,
               @branch_id=branch_id,@patient_id=patient_id,@relationship_type=relationship_type,
               @status=status,@expires_at_utc=expires_at_utc,@actual_row_ver=row_ver
        FROM dbo.patient_access_requests WITH (UPDLOCK,HOLDLOCK)
        WHERE public_id=@request_public_id;
        IF @request_id IS NULL OR @patient_id IS NULL
            THROW 53512,N'Không tìm thấy yêu cầu liên kết có thể xử lý.',1;
        EXEC dbo.sp_assert_permission @actor_user_id,'PATIENT_PORTAL_LINK_MANAGE',@branch_id;
        IF @actual_row_ver<>@expected_row_ver
            THROW 53513,N'Yêu cầu đã được người khác cập nhật.',1;
        IF @status<>'PENDING' OR @expires_at_utc<=SYSUTCDATETIME()
            THROW 53514,N'Yêu cầu không còn ở trạng thái chờ xử lý.',1;
        IF NOT EXISTS (SELECT 1 FROM dbo.v_auth_patient_reference_v1 WHERE patient_id=@patient_id AND status='ACTIVE')
            THROW 53515,N'Hồ sơ bệnh nhân không còn hoạt động.',1;
        IF NOT EXISTS
        (
            SELECT 1 FROM dbo.users u
            JOIN dbo.user_roles ur ON ur.user_id=u.user_id AND ur.is_active=1
              AND ur.valid_from_utc<=SYSUTCDATETIME()
              AND (ur.valid_to_utc IS NULL OR ur.valid_to_utc>SYSUTCDATETIME())
            JOIN dbo.roles role ON role.role_id=ur.role_id AND role.role_code='PATIENT' AND role.is_active=1
            WHERE u.user_id=@requester_user_id AND u.status='ACTIVE' AND u.deleted_at_utc IS NULL
              AND (u.locked_until_utc IS NULL OR u.locked_until_utc<=SYSUTCDATETIME())
        ) THROW 53516,N'Tài khoản yêu cầu không còn đủ điều kiện.',1;

        IF @decision='APPROVED'
        BEGIN
            DECLARE @link_id bigint,@link_status varchar(20),@existing_relationship varchar(20);
            SELECT @link_id=user_patient_access_id,@link_public_id=public_id,
                   @link_status=status,@existing_relationship=relationship_type
            FROM dbo.user_patient_access WITH (UPDLOCK,HOLDLOCK)
            WHERE user_id=@requester_user_id AND patient_id=@patient_id;
            IF @link_id IS NOT NULL AND @link_status='ACTIVE' AND @existing_relationship<>@relationship_type
                THROW 53517,N'Tài khoản đã có một quan hệ khác với hồ sơ này.',1;
            IF @link_id IS NULL
            BEGIN
                SET @link_public_id=NEWID();
                INSERT dbo.user_patient_access
                    (public_id,user_id,patient_id,relationship_type,status,is_booking_allowed,
                     verified_by_user_id,verified_branch_id,verified_at_utc)
                VALUES
                    (@link_public_id,@requester_user_id,@patient_id,@relationship_type,'ACTIVE',1,
                     @actor_user_id,@branch_id,SYSUTCDATETIME());
            END
            ELSE IF @link_status<>'ACTIVE'
            BEGIN
                UPDATE dbo.user_patient_access
                   SET relationship_type=@relationship_type,status='ACTIVE',is_booking_allowed=1,
                       verified_by_user_id=@actor_user_id,verified_branch_id=@branch_id,
                       verified_at_utc=SYSUTCDATETIME(),revoked_by_user_id=NULL,
                       revoked_at_utc=NULL,revocation_reason=NULL
                 WHERE user_patient_access_id=@link_id;
            END;
        END;

        UPDATE dbo.patient_access_requests
           SET status=@decision,decision_reason=LTRIM(RTRIM(@reason)),
               decided_by_user_id=@actor_user_id,decided_at_utc=SYSUTCDATETIME()
         WHERE patient_access_request_id=@request_id AND row_ver=@expected_row_ver;
        IF @@ROWCOUNT<>1 THROW 53513,N'Yêu cầu đã được người khác cập nhật.',1;

        DECLARE @decision_entity_id varchar(100)=CONVERT(varchar(36),@request_public_id);
        DECLARE @decision_audit_json nvarchar(max)=CONCAT(
            N'{"status":"',@decision,N'","relationship":"',@relationship_type,N'"}');
        EXEC dbo.sp_write_audit @actor_user_id=@actor_user_id,@branch_id=@branch_id,
            @action_code='PATIENT_LINK_REQUEST_DECIDED',@entity_type='PATIENT_ACCESS_REQUEST',
            @entity_id=@decision_entity_id,@new_values_json=@decision_audit_json;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_auth_revoke_patient_link
    @actor_user_id bigint,
    @link_public_id uniqueidentifier,
    @reason nvarchar(500)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    EXEC dbo.sp_assert_actor @actor_user_id;
    IF LEN(LTRIM(RTRIM(COALESCE(@reason,N''))))<3
        THROW 53518,N'Bắt buộc nhập lý do thu hồi quyền truy cập.',1;

    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @link_id bigint,@target_user_id bigint,@patient_id bigint,@relationship_type varchar(20),
                @status varchar(20),@verified_branch_id bigint;
        SELECT @link_id=user_patient_access_id,@target_user_id=user_id,@patient_id=patient_id,
               @relationship_type=relationship_type,@status=status,@verified_branch_id=verified_branch_id
        FROM dbo.user_patient_access WITH (UPDLOCK,HOLDLOCK)
        WHERE public_id=@link_public_id;
        IF @link_id IS NULL THROW 53519,N'Không tìm thấy quyền truy cập hồ sơ.',1;
        IF @status='REVOKED' BEGIN COMMIT TRANSACTION; RETURN; END;
        IF @status<>'ACTIVE' THROW 53520,N'Quyền truy cập không còn hoạt động.',1;

        DECLARE @is_own_non_self bit=IIF(@target_user_id=@actor_user_id AND @relationship_type<>'SELF',1,0);
        DECLARE @is_self_owner bit=IIF(@relationship_type<>'SELF' AND EXISTS
        (
            SELECT 1 FROM dbo.user_patient_access owner_access
            WHERE owner_access.user_id=@actor_user_id AND owner_access.patient_id=@patient_id
              AND owner_access.relationship_type='SELF' AND owner_access.status='ACTIVE'
        ),1,0);
        DECLARE @is_staff_allowed bit=IIF(EXISTS
        (
            SELECT 1
            FROM dbo.users u
            JOIN dbo.user_roles ur ON ur.user_id=u.user_id AND ur.is_active=1
              AND ur.valid_from_utc<=SYSUTCDATETIME()
              AND (ur.valid_to_utc IS NULL OR ur.valid_to_utc>SYSUTCDATETIME())
            JOIN dbo.roles role ON role.role_id=ur.role_id AND role.is_active=1
            LEFT JOIN dbo.role_permissions rp ON rp.role_id=role.role_id
            LEFT JOIN dbo.permissions permission ON permission.permission_id=rp.permission_id
            WHERE u.user_id=@actor_user_id AND u.status='ACTIVE' AND u.deleted_at_utc IS NULL
              AND (u.locked_until_utc IS NULL OR u.locked_until_utc<=SYSUTCDATETIME())
              AND (ur.branch_id IS NULL OR ur.branch_id=@verified_branch_id)
              AND (role.role_code='ADMIN' OR permission.permission_code='PATIENT_PORTAL_LINK_MANAGE')
        ),1,0);
        IF @is_own_non_self=0 AND @is_self_owner=0 AND @is_staff_allowed=0
            THROW 51002,N'Bạn không có quyền thu hồi liên kết này.',1;

        UPDATE dbo.user_patient_access
           SET status='REVOKED',is_booking_allowed=0,revoked_by_user_id=@actor_user_id,
               revoked_at_utc=SYSUTCDATETIME(),revocation_reason=LTRIM(RTRIM(@reason))
         WHERE user_patient_access_id=@link_id;
        DECLARE @revoke_entity_id varchar(100)=CONVERT(varchar(36),@link_public_id);
        DECLARE @revoke_audit_json nvarchar(max)=CONCAT(
            N'{"relationship":"',@relationship_type,N'","status":"REVOKED"}');
        EXEC dbo.sp_write_audit @actor_user_id=@actor_user_id,@branch_id=@verified_branch_id,
            @action_code='PATIENT_LINK_REVOKED',@entity_type='PATIENT_ACCESS',
            @entity_id=@revoke_entity_id,@new_values_json=@revoke_audit_json;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_auth_list_patient_link_requests
    @actor_user_id bigint,
    @branch_id bigint,
    @status varchar(20) = NULL,
    @offset int = 0,
    @page_size int = 20
AS
BEGIN
    SET NOCOUNT ON;
    EXEC dbo.sp_assert_permission @actor_user_id,'PATIENT_PORTAL_LINK_MANAGE',@branch_id;
    IF @status IS NOT NULL AND @status NOT IN ('PENDING','APPROVED','REJECTED','CANCELLED','EXPIRED')
        THROW 53521,N'Trạng thái lọc yêu cầu không hợp lệ.',1;
    IF @offset<0 OR @page_size NOT BETWEEN 1 AND 100
        THROW 53522,N'Tham số phân trang không hợp lệ.',1;

    ;WITH request_queue AS
    (
        SELECT r.*,
            CONVERT(varchar(20),CASE WHEN r.status='PENDING' AND r.expires_at_utc<=SYSUTCDATETIME()
                THEN 'EXPIRED' ELSE r.status END) AS effective_status
        FROM dbo.patient_access_requests r
        WHERE r.branch_id=@branch_id AND r.patient_id IS NOT NULL
    )
    SELECT COUNT_BIG(*) OVER() AS total_count,
        CONVERT(varchar(36),r.public_id) AS public_id,
        CONVERT(varchar(36),b.public_id) AS branch_public_id,b.branch_code,b.branch_name,
        CONVERT(varchar(36),u.public_id) AS requester_public_id,u.display_name AS requester_display_name,
        u.email AS requester_email,u.phone AS requester_phone,
        CONVERT(varchar(36),p.public_id) AS patient_public_id,p.patient_code,
        p.full_name AS patient_full_name,p.date_of_birth,
        r.patient_reference_mask,r.relationship_type,r.request_note,r.effective_status AS status,
        r.decision_reason,r.created_at_utc,r.expires_at_utc,r.decided_at_utc,r.row_ver
    FROM request_queue r
    JOIN dbo.branches b ON b.branch_id=r.branch_id
    JOIN dbo.users u ON u.user_id=r.requester_user_id
    JOIN dbo.v_auth_patient_reference_v1 p ON p.patient_id=r.patient_id
    WHERE @status IS NULL OR r.effective_status=@status
    ORDER BY IIF(r.effective_status='PENDING',0,1),r.created_at_utc
    OFFSET @offset ROWS FETCH NEXT @page_size ROWS ONLY;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_bootstrap_first_admin
    @username nvarchar(80),
    @email varchar(254) = NULL,
    @phone varchar(20) = NULL,
    @password_hash varchar(255),
    @display_name nvarchar(200),
    @user_id bigint OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    IF LEN(@password_hash) < 40
        THROW 53000, N'password_hash phải là hash mạnh do backend tạo; không truyền mật khẩu thuần.', 1;

    BEGIN TRY
        BEGIN TRANSACTION;

        IF EXISTS (SELECT 1 FROM dbo.users WITH (UPDLOCK, HOLDLOCK))
            THROW 53001, N'Hệ thống đã có tài khoản; thủ tục bootstrap chỉ được chạy đúng một lần.', 1;

        INSERT dbo.users (username, email, phone, password_hash, display_name, status)
        VALUES (@username, @email, @phone, @password_hash, @display_name, 'ACTIVE');
        SET @user_id = SCOPE_IDENTITY();

        INSERT dbo.user_roles (user_id, role_id, branch_id, granted_by_user_id, is_active)
        SELECT @user_id, role_id, NULL, @user_id, 1
        FROM dbo.roles WHERE role_code = 'ADMIN';

        DECLARE @bootstrap_entity_id varchar(100) = CONVERT(varchar(100), @user_id);
        EXEC dbo.sp_write_audit
            @actor_user_id = @user_id,
            @action_code = 'FIRST_ADMIN_BOOTSTRAPPED',
            @entity_type = 'USER',
            @entity_id = @bootstrap_entity_id,
            @new_values_json = N'{"role":"ADMIN"}';

        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_create_staff_account
    @actor_user_id bigint,
    @branch_id bigint,
    @username nvarchar(80),
    @email varchar(254) = NULL,
    @phone varchar(20) = NULL,
    @password_hash varchar(255),
    @employee_code varchar(30),
    @employee_type varchar(30),
    @full_name nvarchar(200),
    @date_of_birth date = NULL,
    @gender varchar(10) = NULL,
    @address_line nvarchar(300) = NULL,
    @hire_date date,
    @medical_license_no nvarchar(100) = NULL,
    @license_issued_date date = NULL,
    @license_expiry_date date = NULL,
    @academic_title nvarchar(100) = NULL,
    @biography nvarchar(max) = NULL,
    @default_slot_minutes smallint = 30,
    @accepts_online_booking bit = 1,
    @specialty_id bigint = NULL,
    @user_id bigint OUTPUT,
    @employee_id bigint OUTPUT,
    @doctor_id bigint OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    EXEC dbo.sp_assert_permission @actor_user_id, 'USERS_MANAGE', @branch_id;

    IF LEN(@password_hash) < 40
        THROW 53002, N'password_hash phải là hash mạnh do backend tạo.', 1;
    IF NULLIF(LTRIM(RTRIM(@username)),N'') IS NULL OR NULLIF(LTRIM(RTRIM(@employee_code)),'') IS NULL
       OR NULLIF(LTRIM(RTRIM(@full_name)),N'') IS NULL
        THROW 53035, N'Tên đăng nhập, mã nhân viên và họ tên là bắt buộc.', 1;
    IF @employee_type NOT IN
       ('DOCTOR','NURSE','RECEPTIONIST','PHARMACIST','CASHIER','LAB_TECH','TECHNICIAN','MANAGER','OTHER')
        THROW 53003, N'Loại nhân viên không hợp lệ.', 1;
    IF @employee_type = 'DOCTOR' AND @medical_license_no IS NULL
        THROW 53004, N'Bác sĩ bắt buộc có số chứng chỉ hành nghề.', 1;
    IF @date_of_birth IS NOT NULL AND @date_of_birth>=CONVERT(date,SYSUTCDATETIME())
        THROW 53036, N'Ngày sinh phải ở trong quá khứ.',1;
    IF @hire_date>DATEADD(day,31,CONVERT(date,SYSUTCDATETIME()))
        THROW 53037, N'Ngày vào làm không được quá 31 ngày trong tương lai.',1;
    IF @employee_type='DOCTOR' AND (@default_slot_minutes NOT BETWEEN 5 AND 240
       OR (@license_expiry_date IS NOT NULL AND @license_issued_date IS NOT NULL
           AND @license_expiry_date<@license_issued_date))
        THROW 53038, N'Thông tin hành nghề bác sĩ không hợp lệ.',1;

    DECLARE @role_code varchar(50) =
        CASE @employee_type
            WHEN 'DOCTOR' THEN 'DOCTOR'
            WHEN 'NURSE' THEN 'NURSE'
            WHEN 'RECEPTIONIST' THEN 'RECEPTIONIST'
            WHEN 'PHARMACIST' THEN 'PHARMACIST'
            WHEN 'CASHIER' THEN 'CASHIER'
            WHEN 'LAB_TECH' THEN 'LAB_TECH'
            WHEN 'TECHNICIAN' THEN 'LAB_TECH'
            WHEN 'MANAGER' THEN 'MANAGER'
            ELSE NULL
        END;
    SET @doctor_id = NULL;

    BEGIN TRY
        BEGIN TRANSACTION;

        IF NOT EXISTS (SELECT 1 FROM dbo.branches WITH (UPDLOCK, HOLDLOCK)
                       WHERE branch_id = @branch_id AND is_active = 1)
            THROW 53005, N'Chi nhánh không tồn tại hoặc ngừng hoạt động.', 1;

        INSERT dbo.users (username, email, phone, password_hash, display_name, status)
        VALUES (@username, @email, @phone, @password_hash, @full_name, 'ACTIVE');
        SET @user_id = SCOPE_IDENTITY();

        INSERT dbo.employees
            (user_id, primary_branch_id, employee_code, employee_type, full_name,
             date_of_birth, gender, phone, email, address_line, hire_date, employment_status, is_active)
        VALUES
            (@user_id, @branch_id, @employee_code, @employee_type, @full_name,
             @date_of_birth, @gender, @phone, @email, @address_line, @hire_date, 'ACTIVE', 1);
        SET @employee_id = SCOPE_IDENTITY();

        IF @role_code IS NOT NULL
        BEGIN
            INSERT dbo.user_roles
                (user_id, role_id, branch_id, granted_by_user_id, is_active)
            SELECT @user_id, role_id, @branch_id, @actor_user_id, 1
            FROM dbo.roles WHERE role_code = @role_code;
        END;

        IF @employee_type = 'DOCTOR'
        BEGIN
            INSERT dbo.doctors
                (employee_id, medical_license_no, license_issued_date, license_expiry_date,
                 academic_title, biography, default_slot_minutes, accepts_online_booking, is_active)
            VALUES (@employee_id, @medical_license_no, @license_issued_date, @license_expiry_date,
                    @academic_title, @biography, @default_slot_minutes, @accepts_online_booking, 1);
            SET @doctor_id = SCOPE_IDENTITY();

            DECLARE @business_date date;
            EXEC dbo.sp_get_branch_business_date @branch_id, NULL, @business_date OUTPUT;
            INSERT dbo.doctor_branch_assignments
                (doctor_id, branch_id, effective_from, is_primary, is_active)
            VALUES (@doctor_id, @branch_id, @business_date, 1, 1);

            IF @specialty_id IS NULL
                SELECT @specialty_id = specialty_id FROM dbo.specialties WHERE specialty_code = 'GENERAL';
            IF NOT EXISTS (SELECT 1 FROM dbo.specialties WHERE specialty_id = @specialty_id AND is_active = 1)
                THROW 53006, N'Chuyên khoa bác sĩ không hợp lệ.', 1;

            INSERT dbo.doctor_specialties (doctor_id, specialty_id, is_primary)
            VALUES (@doctor_id, @specialty_id, 1);

            INSERT dbo.doctor_services (doctor_id, service_id, is_active)
            SELECT @doctor_id, s.service_id, 1
            FROM dbo.services s
            WHERE s.is_active = 1 AND (s.specialty_id = @specialty_id OR s.specialty_id IS NULL);
        END;

        DECLARE @staff_entity_id varchar(100) = CONVERT(varchar(100), @employee_id);
        DECLARE @staff_audit_json nvarchar(max) =
            CONCAT(N'{"user_id":', @user_id, N',"employee_type":"', @employee_type, N'"}');
        EXEC dbo.sp_write_audit
            @actor_user_id, @branch_id, 'STAFF_ACCOUNT_CREATED', 'EMPLOYEE',
            @staff_entity_id, NULL, @staff_audit_json;

        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_update_staff_account
    @actor_user_id bigint,
    @target_user_id bigint,
    @email varchar(254)=NULL,
    @phone varchar(20)=NULL,
    @full_name nvarchar(200),
    @date_of_birth date=NULL,
    @gender varchar(10)=NULL,
    @address_line nvarchar(300)=NULL,
    @hire_date date,
    @employment_status varchar(20),
    @termination_date date=NULL,
    @medical_license_no nvarchar(100)=NULL,
    @license_issued_date date=NULL,
    @license_expiry_date date=NULL,
    @academic_title nvarchar(100)=NULL,
    @biography nvarchar(max)=NULL,
    @default_slot_minutes smallint=NULL,
    @accepts_online_booking bit=NULL,
    @expected_employee_row_ver binary(8),
    @expected_doctor_row_ver binary(8)=NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF NULLIF(LTRIM(RTRIM(@full_name)),N'') IS NULL
        THROW 53039,N'Họ tên nhân viên là bắt buộc.',1;
    IF @date_of_birth IS NOT NULL AND @date_of_birth>=CONVERT(date,SYSUTCDATETIME())
        THROW 53036,N'Ngày sinh phải ở trong quá khứ.',1;
    IF @employment_status NOT IN ('ACTIVE','ON_LEAVE','SUSPENDED','TERMINATED')
        THROW 53040,N'Trạng thái nhân sự không hợp lệ.',1;
    IF (@employment_status='TERMINATED' AND @termination_date IS NULL)
       OR (@termination_date IS NOT NULL AND @termination_date<@hire_date)
        THROW 53041,N'Ngày nghỉ việc không hợp lệ.',1;

    DECLARE @employee_id bigint,@doctor_id bigint,@branch_id bigint,@employee_type varchar(30),
            @current_employment_status varchar(20);
    SELECT @employee_id=e.employee_id,@branch_id=e.primary_branch_id,@employee_type=e.employee_type,
           @doctor_id=d.doctor_id,@current_employment_status=e.employment_status
    FROM dbo.employees e
    LEFT JOIN dbo.doctors d ON d.employee_id=e.employee_id
    WHERE e.user_id=@target_user_id;
    IF @employee_id IS NULL THROW 53042,N'Tài khoản nhân viên không tồn tại.',1;
    EXEC dbo.sp_assert_permission @actor_user_id,'USERS_MANAGE',@branch_id;
    IF @current_employment_status='TERMINATED' AND @employment_status<>'TERMINATED'
        THROW 53058,N'Không thể khôi phục hồ sơ nhân viên đã nghỉ việc; hãy tạo quy trình tái tuyển dụng riêng.',1;

    IF @employee_type='DOCTOR'
    BEGIN
        IF NULLIF(LTRIM(RTRIM(@medical_license_no)),N'') IS NULL
           OR @default_slot_minutes NOT BETWEEN 5 AND 240
           OR (@license_expiry_date IS NOT NULL AND @license_issued_date IS NOT NULL
               AND @license_expiry_date<@license_issued_date)
            THROW 53038,N'Thông tin hành nghề bác sĩ không hợp lệ.',1;
        IF @expected_doctor_row_ver IS NULL
            THROW 53043,N'Phiên bản hồ sơ bác sĩ là bắt buộc.',1;
    END;

    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @target_is_global_admin bit=IIF(EXISTS
        (
            SELECT 1 FROM dbo.user_roles ur JOIN dbo.roles r ON r.role_id=ur.role_id
            WHERE ur.user_id=@target_user_id AND r.role_code='ADMIN' AND ur.branch_id IS NULL
              AND ur.is_active=1
        ),1,0);
        IF @target_is_global_admin=1 AND NOT EXISTS
        (
            SELECT 1 FROM dbo.user_roles ur JOIN dbo.roles r ON r.role_id=ur.role_id
            WHERE ur.user_id=@actor_user_id AND r.role_code='ADMIN' AND ur.branch_id IS NULL
              AND ur.is_active=1 AND ur.valid_from_utc<=SYSUTCDATETIME()
              AND (ur.valid_to_utc IS NULL OR ur.valid_to_utc>SYSUTCDATETIME())
        ) THROW 51002,N'Chỉ Admin toàn cục được cập nhật hồ sơ của Admin toàn cục.',1;
        IF @actor_user_id=@target_user_id AND @employment_status IN ('SUSPENDED','TERMINATED')
            THROW 53048,N'Không được tự đình chỉ hoặc kết thúc hồ sơ đang đăng nhập.',1;
        IF @target_is_global_admin=1 AND @employment_status IN ('SUSPENDED','TERMINATED')
        BEGIN
            DECLARE @admin_lock_result int;
            EXEC @admin_lock_result=sys.sp_getapplock @Resource=N'security:global-admin',
                @LockMode='Exclusive',@LockOwner='Transaction',@LockTimeout=10000;
            IF @admin_lock_result<0 THROW 53059,N'Không thể khóa tài nguyên bảo vệ Admin toàn cục.',1;
            IF NOT EXISTS
            (
                SELECT 1 FROM dbo.user_roles ur JOIN dbo.roles r ON r.role_id=ur.role_id
                JOIN dbo.users u ON u.user_id=ur.user_id
                WHERE ur.user_id<>@target_user_id AND r.role_code='ADMIN' AND ur.branch_id IS NULL
                  AND ur.is_active=1 AND ur.valid_from_utc<=SYSUTCDATETIME()
                  AND (ur.valid_to_utc IS NULL OR ur.valid_to_utc>SYSUTCDATETIME())
                  AND u.status='ACTIVE' AND u.deleted_at_utc IS NULL
            ) THROW 53050,N'Không được đình chỉ Admin toàn cục cuối cùng.',1;
        END;
        UPDATE dbo.employees WITH (UPDLOCK)
           SET full_name=@full_name,date_of_birth=@date_of_birth,gender=@gender,
               phone=@phone,email=@email,address_line=@address_line,hire_date=@hire_date,
               employment_status=@employment_status,
               termination_date=IIF(@employment_status='TERMINATED',@termination_date,NULL),
               is_active=IIF(@employment_status IN ('SUSPENDED','TERMINATED'),0,1),
               updated_at_utc=SYSUTCDATETIME()
         WHERE employee_id=@employee_id AND row_ver=@expected_employee_row_ver;
        IF @@ROWCOUNT=0 THROW 53044,N'Hồ sơ nhân viên đã được người khác cập nhật.',1;

        UPDATE dbo.users
           SET display_name=@full_name,email=@email,phone=@phone,
               status=IIF(@employment_status IN ('SUSPENDED','TERMINATED'),'DISABLED',status),
               token_version=IIF(@employment_status IN ('SUSPENDED','TERMINATED'),token_version+1,token_version),
               updated_at_utc=SYSUTCDATETIME()
         WHERE user_id=@target_user_id;

        IF @doctor_id IS NOT NULL
        BEGIN
            UPDATE dbo.doctors WITH (UPDLOCK)
               SET medical_license_no=@medical_license_no,license_issued_date=@license_issued_date,
                   license_expiry_date=@license_expiry_date,academic_title=@academic_title,
                   biography=@biography,default_slot_minutes=@default_slot_minutes,
                   accepts_online_booking=@accepts_online_booking,
                   is_active=IIF(@employment_status IN ('SUSPENDED','TERMINATED'),0,1),
                   updated_at_utc=SYSUTCDATETIME()
             WHERE doctor_id=@doctor_id AND row_ver=@expected_doctor_row_ver;
            IF @@ROWCOUNT=0 THROW 53045,N'Hồ sơ bác sĩ đã được người khác cập nhật.',1;
        END;

        IF @employment_status IN ('SUSPENDED','TERMINATED')
            UPDATE dbo.user_sessions SET revoked_at_utc=COALESCE(revoked_at_utc,SYSUTCDATETIME()),
                revocation_reason=COALESCE(revocation_reason,'ACCOUNT_CHANGED')
            WHERE user_id=@target_user_id AND revoked_at_utc IS NULL;

        DECLARE @entity_id varchar(100)=CONVERT(varchar(100),@employee_id);
        DECLARE @audit_json nvarchar(max)=CONCAT(N'{"employmentStatus":"',@employment_status,N'"}');
        EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'STAFF_ACCOUNT_UPDATED','EMPLOYEE',
            @entity_id,NULL,@audit_json;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_set_staff_account_status
    @actor_user_id bigint,
    @target_user_id bigint,
    @status varchar(20),
    @reason nvarchar(500)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF @status NOT IN ('ACTIVE','DISABLED')
        THROW 53046,N'Trạng thái tài khoản chỉ có thể là ACTIVE hoặc DISABLED.',1;
    IF NULLIF(LTRIM(RTRIM(@reason)),N'') IS NULL
        THROW 53047,N'Bắt buộc nhập lý do đổi trạng thái tài khoản.',1;
    IF @actor_user_id=@target_user_id AND @status='DISABLED'
        THROW 53048,N'Không được tự vô hiệu hóa tài khoản đang đăng nhập.',1;

    DECLARE @branch_id bigint,@current_status varchar(20),@employment_status varchar(20);
    SELECT @branch_id=e.primary_branch_id,@employment_status=e.employment_status,
           @current_status=u.status
    FROM dbo.users u JOIN dbo.employees e ON e.user_id=u.user_id
    WHERE u.user_id=@target_user_id AND u.deleted_at_utc IS NULL;
    IF @branch_id IS NULL THROW 53042,N'Tài khoản nhân viên không tồn tại.',1;
    EXEC dbo.sp_assert_permission @actor_user_id,'USERS_MANAGE',@branch_id;
    IF @status='ACTIVE' AND @employment_status='TERMINATED'
        THROW 53049,N'Không thể kích hoạt tài khoản của nhân viên đã nghỉ việc.',1;

    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @target_is_global_admin bit=IIF(EXISTS
        (
            SELECT 1 FROM dbo.user_roles ur JOIN dbo.roles r ON r.role_id=ur.role_id
            WHERE ur.user_id=@target_user_id AND r.role_code='ADMIN' AND ur.branch_id IS NULL
              AND ur.is_active=1
        ),1,0);
        IF @target_is_global_admin=1 AND NOT EXISTS
        (
            SELECT 1 FROM dbo.user_roles ur JOIN dbo.roles r ON r.role_id=ur.role_id
            WHERE ur.user_id=@actor_user_id AND r.role_code='ADMIN' AND ur.branch_id IS NULL
              AND ur.is_active=1 AND ur.valid_from_utc<=SYSUTCDATETIME()
              AND (ur.valid_to_utc IS NULL OR ur.valid_to_utc>SYSUTCDATETIME())
        ) THROW 51002,N'Chỉ Admin toàn cục được đổi trạng thái của Admin toàn cục.',1;
        IF @status='DISABLED' AND @target_is_global_admin=1
        BEGIN
            DECLARE @admin_lock_result int;
            EXEC @admin_lock_result=sys.sp_getapplock @Resource=N'security:global-admin',
                @LockMode='Exclusive',@LockOwner='Transaction',@LockTimeout=10000;
            IF @admin_lock_result<0 THROW 53059,N'Không thể khóa tài nguyên bảo vệ Admin toàn cục.',1;
            IF NOT EXISTS
        (
            SELECT 1 FROM dbo.user_roles ur JOIN dbo.roles r ON r.role_id=ur.role_id
            JOIN dbo.users u ON u.user_id=ur.user_id
            WHERE ur.user_id<>@target_user_id AND r.role_code='ADMIN' AND ur.branch_id IS NULL
              AND ur.is_active=1 AND ur.valid_from_utc<=SYSUTCDATETIME()
              AND (ur.valid_to_utc IS NULL OR ur.valid_to_utc>SYSUTCDATETIME())
              AND u.status='ACTIVE' AND u.deleted_at_utc IS NULL
            ) THROW 53050,N'Không được vô hiệu hóa Admin toàn cục cuối cùng.',1;
        END;

        UPDATE dbo.users WITH (UPDLOCK)
           SET status=@status,failed_login_count=IIF(@status='ACTIVE',0,failed_login_count),
               locked_until_utc=IIF(@status='ACTIVE',NULL,locked_until_utc),
               token_version=token_version+1,updated_at_utc=SYSUTCDATETIME()
         WHERE user_id=@target_user_id AND status<>@status;
        IF @@ROWCOUNT=0 AND @current_status<>@status
            THROW 53042,N'Tài khoản nhân viên không tồn tại.',1;
        UPDATE dbo.user_sessions SET revoked_at_utc=COALESCE(revoked_at_utc,SYSUTCDATETIME()),
            revocation_reason=COALESCE(revocation_reason,'ACCOUNT_CHANGED')
        WHERE user_id=@target_user_id AND revoked_at_utc IS NULL;

        DECLARE @entity_id varchar(100)=CONVERT(varchar(100),@target_user_id);
        DECLARE @audit_json nvarchar(max)=CONCAT(N'{"status":"',@status,N'","reason":"',
            STRING_ESCAPE(@reason,'json'),N'"}');
        EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'STAFF_ACCOUNT_STATUS_CHANGED','USER',
            @entity_id,NULL,@audit_json;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_unlock_staff_account
    @actor_user_id bigint,
    @target_user_id bigint,
    @reason nvarchar(500)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF NULLIF(LTRIM(RTRIM(@reason)),N'') IS NULL
        THROW 53051,N'Bắt buộc nhập lý do mở khóa tài khoản.',1;
    DECLARE @branch_id bigint;
    SELECT @branch_id=e.primary_branch_id FROM dbo.employees e
    JOIN dbo.users u ON u.user_id=e.user_id
    WHERE u.user_id=@target_user_id AND u.deleted_at_utc IS NULL;
    IF @branch_id IS NULL THROW 53042,N'Tài khoản nhân viên không tồn tại.',1;
    EXEC dbo.sp_assert_permission @actor_user_id,'USERS_MANAGE',@branch_id;

    BEGIN TRY
        BEGIN TRANSACTION;
        IF EXISTS
        (
            SELECT 1 FROM dbo.user_roles ur JOIN dbo.roles r ON r.role_id=ur.role_id
            WHERE ur.user_id=@target_user_id AND r.role_code='ADMIN' AND ur.branch_id IS NULL
              AND ur.is_active=1
        ) AND NOT EXISTS
        (
            SELECT 1 FROM dbo.user_roles ur JOIN dbo.roles r ON r.role_id=ur.role_id
            WHERE ur.user_id=@actor_user_id AND r.role_code='ADMIN' AND ur.branch_id IS NULL
              AND ur.is_active=1 AND ur.valid_from_utc<=SYSUTCDATETIME()
              AND (ur.valid_to_utc IS NULL OR ur.valid_to_utc>SYSUTCDATETIME())
        ) THROW 51002,N'Chỉ Admin toàn cục được mở khóa Admin toàn cục.',1;
        UPDATE dbo.users WITH (UPDLOCK)
           SET status=IIF(status='LOCKED','ACTIVE',status),failed_login_count=0,
               locked_until_utc=NULL,token_version=token_version+1,
               updated_at_utc=SYSUTCDATETIME()
         WHERE user_id=@target_user_id AND status<>'DISABLED'
           AND (status='LOCKED' OR locked_until_utc IS NOT NULL OR failed_login_count>0);
        IF @@ROWCOUNT=0 THROW 53052,N'Tài khoản không bị khóa hoặc đang bị vô hiệu hóa.',1;
        UPDATE dbo.user_sessions SET revoked_at_utc=COALESCE(revoked_at_utc,SYSUTCDATETIME()),
            revocation_reason=COALESCE(revocation_reason,'ACCOUNT_CHANGED')
        WHERE user_id=@target_user_id AND revoked_at_utc IS NULL;
        DECLARE @entity_id varchar(100)=CONVERT(varchar(100),@target_user_id);
        DECLARE @audit_json nvarchar(max)=CONCAT(N'{"reason":"',STRING_ESCAPE(@reason,'json'),N'"}');
        EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'STAFF_ACCOUNT_UNLOCKED','USER',
            @entity_id,NULL,@audit_json;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_grant_user_role
    @actor_user_id bigint,
    @target_user_id bigint,
    @role_code varchar(50),
    @branch_id bigint = NULL,
    @valid_to_utc datetime2(3) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF @actor_user_id=@target_user_id
        THROW 53053,N'Không được tự gán quyền cho tài khoản đang đăng nhập.',1;
    IF @role_code='PATIENT'
        THROW 53054,N'Role PATIENT chỉ được cấp qua luồng tài khoản bệnh nhân.',1;
    IF (@role_code='ADMIN' AND @branch_id IS NOT NULL)
       OR (@role_code<>'ADMIN' AND @branch_id IS NULL)
        THROW 53055,N'ADMIN phải ở phạm vi toàn cục; role nhân viên phải thuộc một chi nhánh.',1;
    EXEC dbo.sp_assert_permission @actor_user_id, 'ROLES_MANAGE', @branch_id;

    BEGIN TRY
        BEGIN TRANSACTION;

        IF @role_code='ADMIN'
        BEGIN
            DECLARE @admin_lock_result int;
            EXEC @admin_lock_result=sys.sp_getapplock @Resource=N'security:global-admin',
                @LockMode='Exclusive',@LockOwner='Transaction',@LockTimeout=10000;
            IF @admin_lock_result<0 THROW 53059,N'Không thể khóa tài nguyên bảo vệ Admin toàn cục.',1;
        END;

        DECLARE @role_id bigint;
        SELECT @role_id = role_id FROM dbo.roles WITH (UPDLOCK, HOLDLOCK)
        WHERE role_code = @role_code AND is_active = 1;
        IF @role_id IS NULL THROW 53007, N'Vai trò không tồn tại hoặc đã ngừng.', 1;
        IF @branch_id IS NOT NULL AND NOT EXISTS
           (SELECT 1 FROM dbo.branches WHERE branch_id=@branch_id AND is_active=1)
            THROW 53005,N'Chi nhánh không tồn tại hoặc ngừng hoạt động.',1;
        IF NOT EXISTS (SELECT 1 FROM dbo.users WHERE user_id = @target_user_id AND deleted_at_utc IS NULL)
            THROW 53008, N'Tài khoản đích không tồn tại.', 1;
        IF @valid_to_utc IS NOT NULL AND @valid_to_utc <= SYSUTCDATETIME()
            THROW 53009, N'Thời điểm hết hiệu lực vai trò phải ở tương lai.', 1;
        IF EXISTS
        (
            SELECT 1 FROM dbo.user_roles WITH (UPDLOCK, HOLDLOCK)
            WHERE user_id = @target_user_id AND role_id = @role_id
              AND ((branch_id = @branch_id) OR (branch_id IS NULL AND @branch_id IS NULL))
              AND is_active = 1
        )
            THROW 53010, N'Tài khoản đã có vai trò đang hoạt động trong phạm vi này.', 1;

        INSERT dbo.user_roles
            (user_id, role_id, branch_id, granted_by_user_id, valid_to_utc, is_active)
        VALUES
            (@target_user_id, @role_id, @branch_id, @actor_user_id, @valid_to_utc, 1);

        UPDATE dbo.users SET token_version=token_version+1,updated_at_utc=SYSUTCDATETIME()
        WHERE user_id=@target_user_id;
        UPDATE dbo.user_sessions SET revoked_at_utc=COALESCE(revoked_at_utc,SYSUTCDATETIME()),
            revocation_reason=COALESCE(revocation_reason,'ACCOUNT_CHANGED')
        WHERE user_id=@target_user_id AND revoked_at_utc IS NULL;

        DECLARE @grant_entity_id varchar(100) = CONVERT(varchar(100), @target_user_id);
        DECLARE @grant_audit_json nvarchar(max) = CONCAT(N'{"role":"', @role_code, N'"}');
        EXEC dbo.sp_write_audit
            @actor_user_id, @branch_id, 'USER_ROLE_GRANTED', 'USER',
            @grant_entity_id, NULL, @grant_audit_json;

        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_revoke_user_role
    @actor_user_id bigint,
    @user_role_id bigint,
    @reason nvarchar(500)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF NULLIF(LTRIM(RTRIM(@reason)), N'') IS NULL
        THROW 53011, N'Bắt buộc nhập lý do thu hồi vai trò.', 1;

    DECLARE @branch_id bigint, @target_user_id bigint, @role_code varchar(50);
    SELECT @branch_id = ur.branch_id, @target_user_id = ur.user_id, @role_code = r.role_code
    FROM dbo.user_roles ur JOIN dbo.roles r ON r.role_id = ur.role_id
    WHERE ur.user_role_id = @user_role_id;
    IF @target_user_id IS NULL THROW 53012,N'Vai trò không tồn tại hoặc đã bị thu hồi.',1;
    IF @target_user_id=@actor_user_id
        THROW 53056,N'Không được tự thu hồi vai trò của tài khoản đang đăng nhập.',1;
    EXEC dbo.sp_assert_permission @actor_user_id, 'ROLES_MANAGE', @branch_id;

    BEGIN TRY
        BEGIN TRANSACTION;
        IF @role_code='ADMIN' AND @branch_id IS NULL
        BEGIN
            DECLARE @admin_lock_result int;
            EXEC @admin_lock_result=sys.sp_getapplock @Resource=N'security:global-admin',
                @LockMode='Exclusive',@LockOwner='Transaction',@LockTimeout=10000;
            IF @admin_lock_result<0 THROW 53059,N'Không thể khóa tài nguyên bảo vệ Admin toàn cục.',1;
            IF NOT EXISTS
        (
            SELECT 1 FROM dbo.user_roles ur JOIN dbo.roles r ON r.role_id=ur.role_id
            JOIN dbo.users u ON u.user_id=ur.user_id
            WHERE ur.user_role_id<>@user_role_id AND r.role_code='ADMIN' AND ur.branch_id IS NULL
              AND ur.is_active=1 AND ur.valid_from_utc<=SYSUTCDATETIME()
              AND (ur.valid_to_utc IS NULL OR ur.valid_to_utc>SYSUTCDATETIME())
              AND u.status='ACTIVE' AND u.deleted_at_utc IS NULL
            ) THROW 53057,N'Không được thu hồi Admin toàn cục cuối cùng.',1;
        END;
        UPDATE dbo.user_roles WITH (UPDLOCK, HOLDLOCK)
           SET is_active = 0, valid_to_utc = COALESCE(valid_to_utc, SYSUTCDATETIME())
         WHERE user_role_id = @user_role_id AND is_active = 1;
        IF @@ROWCOUNT = 0 THROW 53012, N'Vai trò không tồn tại hoặc đã bị thu hồi.', 1;

        UPDATE dbo.users SET token_version=token_version+1,updated_at_utc=SYSUTCDATETIME()
        WHERE user_id=@target_user_id;
        UPDATE dbo.user_sessions SET revoked_at_utc=COALESCE(revoked_at_utc,SYSUTCDATETIME()),
            revocation_reason=COALESCE(revocation_reason,'ACCOUNT_CHANGED')
        WHERE user_id=@target_user_id AND revoked_at_utc IS NULL;

        DECLARE @revoke_entity_id varchar(100) = CONVERT(varchar(100), @user_role_id);
        DECLARE @revoke_audit_json nvarchar(max) =
            CONCAT(N'{"reason":"', STRING_ESCAPE(@reason, 'json'), N'"}');
        EXEC dbo.sp_write_audit
            @actor_user_id, @branch_id, 'USER_ROLE_REVOKED', 'USER_ROLE',
            @revoke_entity_id, NULL, @revoke_audit_json;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_create_patient
    @actor_user_id bigint,
    @branch_id bigint,
    @full_name nvarchar(200),
    @date_of_birth date,
    @gender varchar(10),
    @national_id varchar(30) = NULL,
    @health_insurance_no varchar(30) = NULL,
    @phone varchar(20) = NULL,
    @email varchar(254) = NULL,
    @address_line nvarchar(300) = NULL,
    @province nvarchar(100) = NULL,
    @portal_user_id bigint = NULL,
    @relationship_type varchar(20) = 'SELF',
    @duplicate_override bit = 0,
    @duplicate_reason nvarchar(500) = NULL,
    @patient_id bigint OUTPUT,
    @patient_public_id uniqueidentifier = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    EXEC dbo.sp_assert_permission @actor_user_id, 'PATIENTS_MANAGE', @branch_id;

    -- Liên kết portal thuộc Auth Service; Clinic phải gọi workflow riêng sau khi tạo patient.
    IF @portal_user_id IS NOT NULL
        THROW 53139, N'Không tạo liên kết portal từ lệnh tạo bệnh nhân.', 1;

    DECLARE @business_date date;
    EXEC dbo.sp_get_branch_business_date @branch_id, NULL, @business_date OUTPUT;
    IF @date_of_birth > @business_date
        THROW 53013, N'Ngày sinh không được ở tương lai.', 1;
    IF @duplicate_override=1 AND LEN(LTRIM(RTRIM(COALESCE(@duplicate_reason,N''))))<10
        THROW 53631, N'Ghi rõ lý do khi xác nhận tạo hồ sơ có thể trùng.', 1;

    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @lock_result int;
        DECLARE @lock_resource nvarchar(255)=CONCAT(N'patient-registry:',@branch_id);
        EXEC @lock_result=sys.sp_getapplock @Resource=@lock_resource,
            @LockMode='Exclusive',@LockOwner='Transaction',@LockTimeout=10000;
        IF @lock_result<0 THROW 53634,N'Không thể khóa sổ bệnh nhân để kiểm tra trùng.',1;
        DECLARE @phone_normalized varchar(20)=NULLIF(REPLACE(REPLACE(REPLACE(LTRIM(RTRIM(@phone)),' ',''),'-',''),'.',''),'');
        IF COALESCE(@duplicate_override,0)=0 AND EXISTS(
            SELECT 1 FROM dbo.patients WITH (UPDLOCK,HOLDLOCK)
            WHERE registration_branch_id=@branch_id
              AND ((@phone_normalized IS NOT NULL AND phone_normalized=@phone_normalized)
                OR (date_of_birth=@date_of_birth AND full_name=@full_name))
        ) THROW 53630,N'Có hồ sơ có thể trùng. Cần xem và xác nhận trước khi tạo.',1;
        DECLARE @patient_code varchar(40);
        EXEC dbo.sp_next_document_number
            @branch_id, 'PATIENT', @business_date, 'BN', @patient_code OUTPUT;

        INSERT dbo.patients
            (patient_code, registration_branch_id, full_name, date_of_birth, gender, national_id,
             health_insurance_no, phone, email, address_line, province, created_by_user_id)
        VALUES
            (@patient_code, @branch_id, @full_name, @date_of_birth, @gender, @national_id,
             @health_insurance_no, @phone, @email, @address_line, @province, @actor_user_id);
        SET @patient_id = SCOPE_IDENTITY();
        SELECT @patient_public_id=public_id FROM dbo.patients WHERE patient_id=@patient_id;

        DECLARE @patient_entity_id varchar(100) = CONVERT(varchar(100), @patient_id);
        DECLARE @patient_audit_json nvarchar(max) = CONCAT(N'{"patient_code":"', @patient_code,
            N'","duplicateOverride":',CASE WHEN @duplicate_override=1 THEN N'true' ELSE N'false' END,
            CASE WHEN @duplicate_override=1 THEN CONCAT(N',"reason":"',STRING_ESCAPE(@duplicate_reason,'json'),N'"') ELSE N'' END,N'}');
        EXEC dbo.sp_write_audit
            @actor_user_id, @branch_id, 'PATIENT_CREATED', 'PATIENT',
            @patient_entity_id, NULL, @patient_audit_json;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_patient_branches
    @actor_user_id bigint
AS
BEGIN
    SET NOCOUNT ON;
    SELECT CONVERT(varchar(36),b.public_id) AS publicId,b.branch_name AS name
    FROM dbo.branches b
    WHERE b.is_active=1 AND EXISTS(
        SELECT 1 FROM dbo.v_clinic_principal_v1 p
        WHERE p.user_id=@actor_user_id AND p.permission_code='PATIENTS_MANAGE'
          AND (p.role_branch_id IS NULL OR p.role_branch_id=b.branch_id))
    ORDER BY b.branch_name;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_search_patients
    @actor_user_id bigint,
    @branch_id bigint,
    @query nvarchar(100)=NULL,
    @date_of_birth date=NULL
AS
BEGIN
    SET NOCOUNT ON;
    EXEC dbo.sp_assert_permission @actor_user_id,'PATIENTS_MANAGE',@branch_id;
    SELECT TOP (50) CONVERT(varchar(36),public_id) AS publicId,patient_code AS code,
        full_name AS fullName,date_of_birth AS dateOfBirth,gender,phone,status,
        RIGHT(national_id,4) AS nationalIdLast4,row_ver AS rowVersion
    FROM dbo.patients p
    WHERE registration_branch_id=@branch_id AND status<>'MERGED'
      AND (@date_of_birth IS NULL OR date_of_birth=@date_of_birth)
      AND (@query IS NULL OR patient_code LIKE '%'+CONVERT(varchar(100),@query)+'%'
        OR full_name LIKE N'%'+@query+N'%' OR phone_normalized LIKE '%'+REPLACE(REPLACE(REPLACE(CONVERT(varchar(100),@query),' ',''),'-',''),'.','')+'%'
        OR national_id_normalized LIKE '%'+REPLACE(REPLACE(CONVERT(varchar(100),@query),' ',''),'-','')+'%'
        OR EXISTS(SELECT 1 FROM dbo.patients alias
          WHERE alias.merged_into_patient_id=p.patient_id AND
            (alias.patient_code LIKE '%'+CONVERT(varchar(100),@query)+'%'
             OR alias.full_name LIKE N'%'+@query+N'%'
             OR alias.phone_normalized LIKE '%'+REPLACE(REPLACE(REPLACE(CONVERT(varchar(100),@query),' ',''),'-',''),'.','')+'%'
             OR alias.national_id_normalized LIKE '%'+REPLACE(REPLACE(CONVERT(varchar(100),@query),' ',''),'-','')+'%')))
    ORDER BY updated_at_utc DESC,patient_id DESC;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_find_patient_duplicates
    @actor_user_id bigint,
    @branch_id bigint,
    @full_name nvarchar(200),
    @date_of_birth date,
    @phone varchar(20)=NULL,
    @national_id varchar(30)=NULL
AS
BEGIN
    SET NOCOUNT ON;
    EXEC dbo.sp_assert_permission @actor_user_id,'PATIENTS_MANAGE',@branch_id;
    DECLARE @phone_normalized varchar(20)=NULLIF(REPLACE(REPLACE(REPLACE(LTRIM(RTRIM(@phone)),' ',''),'-',''),'.',''),'');
    DECLARE @national_normalized varchar(30)=NULLIF(REPLACE(REPLACE(LTRIM(RTRIM(@national_id)),' ',''),'-',''),'');
    SELECT TOP (10) CONVERT(varchar(36),public_id) AS publicId,patient_code AS code,
        full_name AS fullName,date_of_birth AS dateOfBirth,gender,phone,status,
        RIGHT(national_id,4) AS nationalIdLast4,row_ver AS rowVersion
    FROM dbo.patients p
    WHERE registration_branch_id=@branch_id AND status<>'MERGED'
      AND ((@national_normalized IS NOT NULL AND national_id_normalized=@national_normalized)
        OR (@phone_normalized IS NOT NULL AND phone_normalized=@phone_normalized)
        OR (date_of_birth=@date_of_birth AND full_name=@full_name)
        OR EXISTS(SELECT 1 FROM dbo.patients alias WHERE alias.merged_into_patient_id=p.patient_id
          AND ((@national_normalized IS NOT NULL AND alias.national_id_normalized=@national_normalized)
            OR (@phone_normalized IS NOT NULL AND alias.phone_normalized=@phone_normalized)
            OR (alias.date_of_birth=@date_of_birth AND alias.full_name=@full_name))))
    ORDER BY CASE WHEN @national_normalized IS NOT NULL AND national_id_normalized=@national_normalized THEN 0
                  WHEN @phone_normalized IS NOT NULL AND phone_normalized=@phone_normalized THEN 1 ELSE 2 END,
             updated_at_utc DESC;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_get_patient
    @actor_user_id bigint,
    @branch_id bigint,
    @patient_public_id uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    EXEC dbo.sp_assert_permission @actor_user_id,'PATIENTS_MANAGE',@branch_id;
    SELECT CONVERT(varchar(36),p.public_id) AS publicId,p.patient_code AS code,
        CONVERT(varchar(36),b.public_id) AS branchPublicId,b.branch_name AS branchName,
        p.full_name AS fullName,p.date_of_birth AS dateOfBirth,p.gender,p.national_id AS nationalId,
        p.health_insurance_no AS healthInsuranceNo,p.phone,p.email,p.address_line AS addressLine,
        p.province,p.status,RIGHT(p.national_id,4) AS nationalIdLast4,p.row_ver AS rowVersion
    FROM dbo.patients p JOIN dbo.branches b ON b.branch_id=p.registration_branch_id
    WHERE p.public_id=@patient_public_id AND p.registration_branch_id=@branch_id AND p.status<>'MERGED';
    SELECT ec.full_name AS fullName,ec.relationship_name AS relationshipName,
        ec.phone,ec.is_primary AS isPrimary
    FROM dbo.patient_emergency_contacts ec
    JOIN dbo.patients p ON p.patient_id=ec.patient_id
    WHERE p.public_id=@patient_public_id AND p.registration_branch_id=@branch_id
      AND p.status<>'MERGED' AND ec.is_active=1
    ORDER BY ec.is_primary DESC,ec.emergency_contact_id;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_preview_patient_merge
    @actor_user_id bigint,
    @source_public_id uniqueidentifier,
    @target_public_id uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    EXEC dbo.sp_assert_permission @actor_user_id,'PATIENTS_MERGE',NULL;
    IF @source_public_id=@target_public_id THROW 53660,N'Chọn hai hồ sơ khác nhau.',1;
    DECLARE @source_id bigint,@target_id bigint;
    SELECT @source_id=patient_id FROM dbo.patients WHERE public_id=@source_public_id AND status='ACTIVE';
    SELECT @target_id=patient_id FROM dbo.patients WHERE public_id=@target_public_id AND status='ACTIVE';
    IF @source_id IS NULL OR @target_id IS NULL THROW 53635,N'Không tìm thấy hồ sơ đang hoạt động.',1;
    SELECT CONVERT(varchar(36),s.public_id) AS sourcePublicId,s.patient_code AS sourceCode,
           s.full_name AS sourceName,s.date_of_birth AS sourceDateOfBirth,s.gender AS sourceGender,
           CONVERT(varchar(36),sb.public_id) AS sourceBranchPublicId,sb.branch_name AS sourceBranchName,
           RIGHT(s.national_id,4) AS sourceNationalIdLast4,s.row_ver AS sourceRowVersion,
           CONVERT(varchar(36),t.public_id) AS targetPublicId,t.patient_code AS targetCode,
           t.full_name AS targetName,t.date_of_birth AS targetDateOfBirth,t.gender AS targetGender,
           CONVERT(varchar(36),tb.public_id) AS targetBranchPublicId,tb.branch_name AS targetBranchName,
           RIGHT(t.national_id,4) AS targetNationalIdLast4,t.row_ver AS targetRowVersion,
           (SELECT COUNT(*) FROM dbo.appointments WHERE patient_id=@source_id) AS sourceAppointments,
           (SELECT COUNT(*) FROM dbo.encounters WHERE patient_id=@source_id AND status='SIGNED') AS sourceSignedEncounters,
           (SELECT COUNT(*) FROM dbo.invoices WHERE patient_id=@source_id) AS sourceInvoices,
           (SELECT COUNT(*) FROM dbo.user_patient_access WHERE patient_id=@source_id AND status='ACTIVE') AS sourceActiveLinks,
           (SELECT COUNT(*) FROM dbo.patient_allergies WHERE patient_id=@source_id AND is_active=1) AS sourceActiveAllergies,
           (SELECT COUNT(*) FROM dbo.patient_conditions WHERE patient_id=@source_id AND status<>'RESOLVED') AS sourceOpenConditions,
           (SELECT COUNT(*) FROM dbo.patient_emergency_contacts WHERE patient_id=@source_id AND is_active=1) AS sourceActiveContacts,
           CONVERT(bit,CASE WHEN s.date_of_birth=t.date_of_birth AND s.gender=t.gender AND
             (s.national_id_normalized IS NULL OR t.national_id_normalized IS NULL OR
              s.national_id_normalized=t.national_id_normalized) THEN 1 ELSE 0 END) AS identityCompatible,
           CONVERT(bit,CASE WHEN EXISTS(SELECT 1 FROM dbo.appointments WHERE patient_id=@source_id
               AND status IN ('PENDING','CONFIRMED','CHECKED_IN','IN_PROGRESS')) OR
             EXISTS(SELECT 1 FROM dbo.encounters WHERE patient_id=@source_id
               AND status NOT IN ('SIGNED','CANCELLED')) OR
             EXISTS(SELECT 1 FROM dbo.patient_access_requests WHERE patient_id=@source_id AND status='PENDING') OR
             EXISTS(SELECT 1 FROM dbo.user_patient_access WHERE patient_id=@source_id AND status='PENDING')
               THEN 1 ELSE 0 END) AS hasOpenWork,
           CONVERT(bit,CASE WHEN EXISTS(SELECT 1 FROM dbo.patients WHERE merged_into_patient_id=@source_id)
               THEN 1 ELSE 0 END) AS hasInboundMerge,
           CONVERT(bit,CASE WHEN EXISTS(SELECT 1 FROM dbo.user_patient_access a
               JOIN dbo.user_patient_access b ON b.user_id=a.user_id AND b.patient_id=@target_id
               WHERE a.patient_id=@source_id AND a.status='ACTIVE'
                 AND (b.status<>'ACTIVE' OR b.relationship_type<>a.relationship_type))
             OR (SELECT COUNT(DISTINCT user_id) FROM dbo.user_patient_access
               WHERE patient_id IN (@source_id,@target_id) AND relationship_type='SELF' AND status='ACTIVE')>1
               THEN 1 ELSE 0 END) AS hasLinkConflict,
           CONVERT(bit,CASE WHEN EXISTS(SELECT 1 FROM dbo.patient_emergency_contacts
               WHERE patient_id=@source_id AND is_active=1)
             AND EXISTS(SELECT 1 FROM dbo.patient_emergency_contacts
               WHERE patient_id=@target_id AND is_active=1)
               THEN 1 ELSE 0 END) AS hasContactConflict
    FROM dbo.patients s JOIN dbo.patients t ON t.patient_id=@target_id
    LEFT JOIN dbo.branches sb ON sb.branch_id=s.registration_branch_id
    LEFT JOIN dbo.branches tb ON tb.branch_id=t.registration_branch_id
    WHERE s.patient_id=@source_id;
    DECLARE @entity_id varchar(100)=CONVERT(varchar(36),@source_public_id);
    EXEC dbo.sp_write_audit @actor_user_id,NULL,'PATIENT_MERGE_PREVIEW_READ','PATIENT',
        @entity_id=@entity_id;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_merge_patients
    @actor_user_id bigint,
    @source_public_id uniqueidentifier,
    @target_public_id uniqueidentifier,
    @source_row_ver binary(8),
    @target_row_ver binary(8),
    @reason nvarchar(500)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    EXEC dbo.sp_assert_permission @actor_user_id,'PATIENTS_MERGE',NULL;
    IF @source_public_id=@target_public_id THROW 53660,N'Chọn hai hồ sơ khác nhau.',1;
    IF LEN(TRIM(COALESCE(@reason,N'')))<20 OR LEN(@reason)>500
        THROW 53661,N'Cần lý do gộp hồ sơ từ 20 đến 500 ký tự.',1;
    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @source_id bigint,@target_id bigint,@source_version binary(8),@target_version binary(8),
                @source_dob date,@target_dob date,@source_gender varchar(10),@target_gender varchar(10),
                @source_national varchar(30),@source_national_raw varchar(30),
                @target_national varchar(30),
                @source_branch_id bigint,@target_branch_id bigint,@source_code varchar(30),@target_code varchar(30),
                @lock_result int,@range_count bigint;
        EXEC @lock_result=sys.sp_getapplock @Resource=N'patient-merge',@LockMode='Exclusive',
            @LockOwner='Transaction',@LockTimeout=10000;
        IF @lock_result<0 THROW 53662,N'Không lấy được khóa gộp hồ sơ.',1;
        SELECT @source_id=patient_id,@source_version=row_ver,@source_dob=date_of_birth,@source_gender=gender,
               @source_national=national_id_normalized,@source_national_raw=national_id,
               @source_branch_id=registration_branch_id,
               @source_code=patient_code
        FROM dbo.patients WITH (UPDLOCK,HOLDLOCK)
        WHERE public_id=@source_public_id AND status='ACTIVE';
        SELECT @target_id=patient_id,@target_version=row_ver,@target_dob=date_of_birth,@target_gender=gender,
               @target_national=national_id_normalized,@target_branch_id=registration_branch_id,
               @target_code=patient_code
        FROM dbo.patients WITH (UPDLOCK,HOLDLOCK)
        WHERE public_id=@target_public_id AND status='ACTIVE';
        IF @source_id IS NULL OR @target_id IS NULL THROW 53635,N'Không tìm thấy hồ sơ đang hoạt động.',1;
        IF @source_row_ver IS NULL OR @target_row_ver IS NULL OR
           @source_version<>@source_row_ver OR @target_version<>@target_row_ver
            THROW 53636,N'Hồ sơ đã thay đổi; tải lại trước khi gộp.',1;
        IF @source_dob<>@target_dob OR @source_gender<>@target_gender OR
           (@source_national IS NOT NULL AND @target_national IS NOT NULL AND @source_national<>@target_national)
            THROW 53663,N'Ngày sinh, giới tính hoặc định danh không khớp; cần đối chiếu ngoài luồng.',1;
        IF EXISTS(SELECT 1 FROM dbo.patients WHERE merged_into_patient_id=@source_id)
            THROW 53664,N'Nguồn đã có hồ sơ gộp vào; hãy chọn hồ sơ chuẩn khác.',1;
        SELECT @range_count=COUNT_BIG(*) FROM dbo.user_patient_access WITH
            (UPDLOCK,HOLDLOCK,INDEX(IX_user_patient_access_patient))
            WHERE patient_id IN (@source_id,@target_id);
        SELECT @range_count=COUNT_BIG(*) FROM dbo.patient_access_requests WITH
            (UPDLOCK,HOLDLOCK,INDEX(IX_patient_access_requests_patient_status))
            WHERE patient_id=@source_id;
        IF EXISTS(SELECT 1 FROM dbo.appointments WITH (UPDLOCK,HOLDLOCK)
                  WHERE patient_id=@source_id AND status IN ('PENDING','CONFIRMED','CHECKED_IN','IN_PROGRESS'))
           OR EXISTS(SELECT 1 FROM dbo.encounters WITH (UPDLOCK,HOLDLOCK)
                     WHERE patient_id=@source_id AND status NOT IN ('SIGNED','CANCELLED'))
           OR EXISTS(SELECT 1 FROM dbo.patient_access_requests WHERE patient_id=@source_id AND status='PENDING')
           OR EXISTS(SELECT 1 FROM dbo.user_patient_access WHERE patient_id=@source_id AND status='PENDING')
            THROW 53665,N'Hồ sơ nguồn còn lịch, lượt khám hoặc yêu cầu liên kết chưa kết thúc.',1;
        IF EXISTS(SELECT 1 FROM dbo.user_patient_access a WITH (UPDLOCK,HOLDLOCK)
                  JOIN dbo.user_patient_access b WITH (UPDLOCK,HOLDLOCK)
                    ON b.user_id=a.user_id AND b.patient_id=@target_id
                  WHERE a.patient_id=@source_id AND a.status='ACTIVE'
                    AND (b.status<>'ACTIVE' OR b.relationship_type<>a.relationship_type))
           OR EXISTS(SELECT 1 FROM dbo.user_patient_access a
                     JOIN dbo.user_patient_access b ON b.patient_id=@target_id
                       AND b.relationship_type='SELF' AND b.status='ACTIVE' AND b.user_id<>a.user_id
                     WHERE a.patient_id=@source_id AND a.relationship_type='SELF' AND a.status='ACTIVE')
           OR (SELECT COUNT(DISTINCT user_id) FROM dbo.user_patient_access
               WHERE patient_id IN (@source_id,@target_id) AND relationship_type='SELF' AND status='ACTIVE')>1
            THROW 53666,N'Liên kết tài khoản giữa hai hồ sơ xung đột; cần xử lý trước khi gộp.',1;
        IF EXISTS(SELECT 1 FROM dbo.patient_emergency_contacts WITH
                      (UPDLOCK,HOLDLOCK,INDEX(IX_patient_emergency_contacts_patient_active))
                  WHERE patient_id=@source_id AND is_active=1)
           AND EXISTS(SELECT 1 FROM dbo.patient_emergency_contacts WITH
                      (UPDLOCK,HOLDLOCK,INDEX(IX_patient_emergency_contacts_patient_active))
                      WHERE patient_id=@target_id AND is_active=1)
            THROW 53667,N'Cả hai hồ sơ có liên hệ khẩn cấp; cần xử lý trước khi gộp.',1;
        DECLARE @source_snapshot nvarchar(max)=(SELECT public_id AS publicId,patient_code AS code,
            full_name AS fullName,date_of_birth AS dateOfBirth,gender,national_id AS nationalId,
            health_insurance_no AS healthInsuranceNo,phone,email,address_line AS addressLine,
            province,status,registration_branch_id AS registrationBranchId
            FROM dbo.patients WHERE patient_id=@source_id
            FOR JSON PATH,INCLUDE_NULL_VALUES,WITHOUT_ARRAY_WRAPPER);
        IF NOT EXISTS(SELECT 1 FROM dbo.patient_emergency_contacts WHERE patient_id=@target_id AND is_active=1)
            INSERT dbo.patient_emergency_contacts(patient_id,full_name,relationship_name,phone,is_primary)
            SELECT @target_id,full_name,relationship_name,phone,is_primary
            FROM dbo.patient_emergency_contacts WHERE patient_id=@source_id AND is_active=1;
        INSERT dbo.user_patient_access(user_id,patient_id,relationship_type,status,is_booking_allowed,
            verified_by_user_id,verified_branch_id,verified_at_utc)
        SELECT a.user_id,@target_id,a.relationship_type,'ACTIVE',a.is_booking_allowed,
               a.verified_by_user_id,a.verified_branch_id,a.verified_at_utc
        FROM dbo.user_patient_access a
        WHERE a.patient_id=@source_id AND a.status='ACTIVE'
          AND NOT EXISTS(SELECT 1 FROM dbo.user_patient_access b
                         WHERE b.user_id=a.user_id AND b.patient_id=@target_id);
        UPDATE dbo.user_patient_access SET status='REVOKED',revoked_at_utc=SYSUTCDATETIME(),
            revoked_by_user_id=@actor_user_id,revocation_reason=N'Gộp vào hồ sơ '+@target_code
        WHERE patient_id=@source_id AND status='ACTIVE';
        UPDATE dbo.patients SET status='MERGED',merged_into_patient_id=@target_id,
            national_id=CASE WHEN @target_national IS NULL THEN NULL ELSE national_id END,
            updated_at_utc=SYSUTCDATETIME()
        WHERE patient_id=@source_id;
        UPDATE t SET national_id=COALESCE(t.national_id,@source_national_raw),
            health_insurance_no=COALESCE(t.health_insurance_no,s.health_insurance_no),
            phone=COALESCE(t.phone,s.phone),email=COALESCE(t.email,s.email),
            address_line=COALESCE(t.address_line,s.address_line),province=COALESCE(t.province,s.province),
            blood_type=COALESCE(t.blood_type,s.blood_type),occupation=COALESCE(t.occupation,s.occupation),
            updated_at_utc=SYSUTCDATETIME()
        FROM dbo.patients t JOIN dbo.patients s ON s.patient_id=@source_id
        WHERE t.patient_id=@target_id;
        INSERT dbo.patient_merge_history(source_patient_id,target_patient_id,performed_by_user_id,reason,source_snapshot_json)
        VALUES(@source_id,@target_id,@actor_user_id,TRIM(@reason),@source_snapshot);
        DECLARE @audit_json nvarchar(max)=CONCAT(N'{"sourcePublicId":"',CONVERT(varchar(36),@source_public_id),
            N'","targetPublicId":"',CONVERT(varchar(36),@target_public_id),N'","reason":"',
            STRING_ESCAPE(TRIM(@reason),'json'),N'"}');
        DECLARE @entity_id varchar(100)=CONVERT(varchar(36),@source_public_id);
        EXEC dbo.sp_write_audit @actor_user_id,@target_branch_id,'PATIENT_MERGED','PATIENT',
            @entity_id=@entity_id,@new_values_json=@audit_json;
        COMMIT TRANSACTION;
        SELECT CONVERT(varchar(36),@source_public_id) AS sourcePublicId,@source_code AS sourceCode,
               CONVERT(varchar(36),@target_public_id) AS targetPublicId,@target_code AS targetCode,
               SYSUTCDATETIME() AS mergedAtUtc;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_list_patient_merge_history
    @actor_user_id bigint,
    @target_public_id uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    EXEC dbo.sp_assert_permission @actor_user_id,'PATIENTS_MERGE',NULL;
    DECLARE @target_id bigint=(SELECT patient_id FROM dbo.patients
        WHERE public_id=@target_public_id AND status='ACTIVE');
    IF @target_id IS NULL THROW 53635,N'Không tìm thấy hồ sơ chuẩn đang hoạt động.',1;
    SELECT CONVERT(varchar(36),source.public_id) AS sourcePublicId,source.patient_code AS sourceCode,
           JSON_VALUE(history.source_snapshot_json,'$.fullName') AS sourceName,
           CONVERT(varchar(36),target.public_id) AS targetPublicId,target.patient_code AS targetCode,
           history.reason,history.merged_at_utc AS mergedAtUtc,
           CONVERT(varchar(36),actor.public_id) AS performedByPublicId,
           actor.display_name AS performedByName
    FROM dbo.patient_merge_history history
    JOIN dbo.patients source ON source.patient_id=history.source_patient_id
    JOIN dbo.patients target ON target.patient_id=history.target_patient_id
    JOIN dbo.users actor ON actor.user_id=history.performed_by_user_id
    WHERE history.target_patient_id=@target_id
    ORDER BY history.merged_at_utc DESC,history.patient_merge_id DESC;
    DECLARE @entity_id varchar(100)=CONVERT(varchar(36),@target_public_id);
    EXEC dbo.sp_write_audit @actor_user_id,NULL,'PATIENT_MERGE_HISTORY_READ','PATIENT',@entity_id=@entity_id;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_replace_emergency_contacts
    @actor_user_id bigint,
    @branch_id bigint,
    @patient_public_id uniqueidentifier,
    @contacts_json nvarchar(max),
    @expected_row_ver binary(8),
    @patient_self bit=0
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF ISNULL(@patient_self,0)=1 EXEC dbo.sp_assert_actor @actor_user_id;
    ELSE EXEC dbo.sp_assert_permission @actor_user_id,'PATIENTS_MANAGE',@branch_id;
    IF ISJSON(@contacts_json)<>1 OR LEFT(LTRIM(@contacts_json),1)<>N'['
        THROW 53637,N'Danh sách liên hệ khẩn cấp không hợp lệ.',1;
    DECLARE @contacts TABLE(full_name nvarchar(200),relationship_name nvarchar(80),phone varchar(20),is_primary bit);
    INSERT @contacts(full_name,relationship_name,phone,is_primary)
    SELECT TRIM(full_name),NULLIF(TRIM(relationship_name),N''),TRIM(phone),is_primary
    FROM OPENJSON(@contacts_json) WITH (
        full_name nvarchar(200) '$.fullName',relationship_name nvarchar(80) '$.relationshipName',
        phone varchar(20) '$.phone',is_primary bit '$.isPrimary');
    IF (SELECT COUNT(*) FROM @contacts)>5 OR
       (SELECT COUNT(*) FROM @contacts WHERE is_primary=1)<>CASE WHEN EXISTS(SELECT 1 FROM @contacts) THEN 1 ELSE 0 END OR
       EXISTS(SELECT 1 FROM @contacts WHERE full_name IS NULL OR LEN(full_name)<2 OR
           phone IS NULL OR LEN(phone)<7 OR PATINDEX('%[^0-9+(). -]%',phone)>0 OR is_primary IS NULL)
        THROW 53637,N'Cần tối đa 5 liên hệ, đúng một liên hệ chính và tên/số điện thoại hợp lệ.',1;
    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @patient_id bigint,@stored_version binary(8);
        SELECT @patient_id=patient_id,@stored_version=row_ver FROM dbo.patients WITH (UPDLOCK,HOLDLOCK)
        WHERE public_id=@patient_public_id AND registration_branch_id=@branch_id AND status<>'MERGED';
        IF @patient_id IS NULL THROW 53635,N'Không tìm thấy bệnh nhân trong chi nhánh.',1;
        IF @patient_self=1 AND NOT EXISTS (
            SELECT 1 FROM dbo.user_patient_access a WITH (HOLDLOCK)
            JOIN dbo.user_roles ur ON ur.user_id=a.user_id AND ur.is_active=1
            JOIN dbo.roles r ON r.role_id=ur.role_id AND r.role_code='PATIENT' AND r.is_active=1
            WHERE a.user_id=@actor_user_id AND a.patient_id=@patient_id
              AND a.relationship_type='SELF' AND a.status='ACTIVE'
              AND a.verified_at_utc IS NOT NULL AND a.revoked_at_utc IS NULL
              AND ur.valid_from_utc<=SYSUTCDATETIME()
              AND (ur.valid_to_utc IS NULL OR ur.valid_to_utc>SYSUTCDATETIME())
              AND (ur.branch_id IS NULL OR ur.branch_id=@branch_id)
        ) THROW 51002,N'Không có quyền sửa liên hệ khẩn cấp của hồ sơ này.',1;
        IF @expected_row_ver IS NULL OR @stored_version<>@expected_row_ver
            THROW 53636,N'Hồ sơ đã được cập nhật bởi người khác.',1;
        UPDATE dbo.patient_emergency_contacts SET is_active=0
        WHERE patient_id=@patient_id AND is_active=1;
        INSERT dbo.patient_emergency_contacts(patient_id,full_name,relationship_name,phone,is_primary)
        SELECT @patient_id,full_name,relationship_name,phone,is_primary FROM @contacts;
        UPDATE dbo.patients SET updated_at_utc=SYSUTCDATETIME() WHERE patient_id=@patient_id;
        DECLARE @audit_json nvarchar(max)=CONCAT(N'{"contactCount":',(SELECT COUNT(*) FROM @contacts),N'}');
        DECLARE @audit_entity_id varchar(100)=CONVERT(varchar(100),@patient_public_id);
        EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'PATIENT_EMERGENCY_CONTACTS_UPDATED','PATIENT',
            @entity_id=@audit_entity_id,@new_values_json=@audit_json;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_get_my_emergency_contacts
    @actor_user_id bigint,
    @patient_public_id uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    EXEC dbo.sp_assert_actor @actor_user_id;
    DECLARE @patient_id bigint,@branch_id bigint;
    SELECT @patient_id=p.patient_id,@branch_id=p.registration_branch_id
    FROM dbo.patients p
    WHERE p.public_id=@patient_public_id AND p.status='ACTIVE';
    IF @patient_id IS NULL THROW 53635,N'Không tìm thấy hồ sơ bệnh nhân.',1;
    IF NOT EXISTS (
        SELECT 1 FROM dbo.user_patient_access a
        JOIN dbo.user_roles ur ON ur.user_id=a.user_id AND ur.is_active=1
        JOIN dbo.roles r ON r.role_id=ur.role_id AND r.role_code='PATIENT' AND r.is_active=1
        WHERE a.user_id=@actor_user_id AND a.patient_id=@patient_id
          AND a.relationship_type='SELF' AND a.status='ACTIVE'
          AND a.verified_at_utc IS NOT NULL AND a.revoked_at_utc IS NULL
          AND ur.valid_from_utc<=SYSUTCDATETIME()
          AND (ur.valid_to_utc IS NULL OR ur.valid_to_utc>SYSUTCDATETIME())
          AND (ur.branch_id IS NULL OR ur.branch_id=@branch_id)
    ) THROW 51002,N'Không có quyền xem liên hệ khẩn cấp của hồ sơ này.',1;
    SELECT CONVERT(varchar(36),p.public_id) AS patientPublicId,p.row_ver AS rowVersion
    FROM dbo.patients p WHERE p.patient_id=@patient_id;
    SELECT ec.full_name AS fullName,ec.relationship_name AS relationshipName,
           ec.phone,ec.is_primary AS isPrimary
    FROM dbo.patient_emergency_contacts ec
    WHERE ec.patient_id=@patient_id AND ec.is_active=1
    ORDER BY ec.is_primary DESC,ec.emergency_contact_id;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_replace_my_emergency_contacts
    @actor_user_id bigint,
    @patient_public_id uniqueidentifier,
    @contacts_json nvarchar(max),
    @expected_row_ver binary(8)
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @branch_id bigint;
    SELECT @branch_id=registration_branch_id FROM dbo.patients
    WHERE public_id=@patient_public_id AND status='ACTIVE';
    IF @branch_id IS NULL THROW 53635,N'Không tìm thấy hồ sơ bệnh nhân.',1;
    EXEC dbo.sp_clinic_replace_emergency_contacts
        @actor_user_id=@actor_user_id,@branch_id=@branch_id,
        @patient_public_id=@patient_public_id,@contacts_json=@contacts_json,
        @expected_row_ver=@expected_row_ver,@patient_self=1;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_update_patient
    @actor_user_id bigint,
    @branch_id bigint,
    @patient_public_id uniqueidentifier,
    @full_name nvarchar(200),
    @date_of_birth date,
    @gender varchar(10),
    @national_id varchar(30)=NULL,
    @health_insurance_no varchar(30)=NULL,
    @phone varchar(20)=NULL,
    @email varchar(254)=NULL,
    @address_line nvarchar(300)=NULL,
    @province nvarchar(100)=NULL,
    @expected_row_ver binary(8)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    EXEC dbo.sp_assert_permission @actor_user_id,'PATIENTS_MANAGE',@branch_id;
    DECLARE @business_date date;
    EXEC dbo.sp_get_branch_business_date @branch_id,NULL,@business_date OUTPUT;
    IF @date_of_birth>@business_date THROW 53013,N'Ngày sinh không được ở tương lai.',1;
    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @patient_id bigint,@stored_version binary(8);
        SELECT @patient_id=patient_id,@stored_version=row_ver FROM dbo.patients WITH (UPDLOCK,HOLDLOCK)
        WHERE public_id=@patient_public_id AND registration_branch_id=@branch_id AND status<>'MERGED';
        IF @patient_id IS NULL THROW 53635,N'Không tìm thấy bệnh nhân trong chi nhánh.',1;
        IF @expected_row_ver IS NULL OR @stored_version<>@expected_row_ver
            THROW 53636,N'Hồ sơ đã được cập nhật bởi người khác.',1;
        UPDATE dbo.patients SET full_name=@full_name,date_of_birth=@date_of_birth,gender=@gender,
            national_id=@national_id,health_insurance_no=@health_insurance_no,phone=@phone,email=@email,
            address_line=@address_line,province=@province,updated_at_utc=SYSUTCDATETIME()
        WHERE patient_id=@patient_id;
        DECLARE @patient_entity_id varchar(100)=CONVERT(varchar(100),@patient_public_id);
        EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'PATIENT_UPDATED','PATIENT',
            @entity_id=@patient_entity_id,
            @new_values_json=N'{"administrativeFieldsUpdated":true}';
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_assert_patient_care
    @actor_user_id bigint,
    @branch_id bigint,
    @patient_public_id uniqueidentifier,
    @patient_id bigint OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    EXEC dbo.sp_assert_permission @actor_user_id,'ENCOUNTERS_CLINICAL',@branch_id;
    SELECT @patient_id=patient_id FROM dbo.patients
    WHERE public_id=@patient_public_id AND status='ACTIVE';
    IF @patient_id IS NULL THROW 53635,N'Không tìm thấy bệnh nhân.',1;
    IF NOT EXISTS (
        SELECT 1 FROM dbo.encounters en
        WHERE en.patient_id=@patient_id AND en.branch_id=@branch_id
          AND en.status IN ('WAITING','IN_PROGRESS')
          AND (EXISTS (SELECT 1 FROM dbo.doctors d JOIN dbo.employees e ON e.employee_id=d.employee_id
                        WHERE d.doctor_id=en.attending_doctor_id AND e.user_id=@actor_user_id)
               OR (en.created_by_user_id=@actor_user_id AND EXISTS(
                    SELECT 1 FROM dbo.v_clinic_principal_v1 pr WHERE pr.user_id=@actor_user_id
                      AND pr.role_code='NURSE' AND (pr.role_branch_id IS NULL OR pr.role_branch_id=@branch_id))))
    ) THROW 53650,N'Không có quan hệ chăm sóc đang hiệu lực với bệnh nhân.',1;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_get_patient_clinical_summary
    @actor_user_id bigint,
    @branch_id bigint,
    @patient_public_id uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @patient_id bigint;
    EXEC dbo.sp_clinic_assert_patient_care @actor_user_id,@branch_id,@patient_public_id,@patient_id OUTPUT;
    BEGIN TRANSACTION;
    DECLARE @clinical_entity_id varchar(100)=CONVERT(varchar(100),@patient_public_id);
    EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'PATIENT_CLINICAL_SUMMARY_READ','PATIENT',
        @entity_id=@clinical_entity_id;
    SELECT CONVERT(varchar(36),public_id) AS publicId,patient_code AS code,full_name AS fullName,
        date_of_birth AS dateOfBirth,gender
    FROM dbo.patients WHERE patient_id=@patient_id;
    SELECT CONVERT(varchar(36),public_id) AS publicId,allergen_name AS allergenName,
        allergy_type AS type,severity,reaction,noted_at AS notedAt
    FROM dbo.patient_allergies WHERE patient_id IN
      (SELECT patient_id FROM dbo.v_patient_identity_members WHERE canonical_patient_id=@patient_id)
      AND is_active=1 ORDER BY severity DESC,created_at_utc DESC;
    SELECT CONVERT(varchar(36),public_id) AS publicId,condition_code AS code,
        condition_name AS name,diagnosed_date AS diagnosedDate,status,notes
    FROM dbo.patient_conditions WHERE patient_id IN
      (SELECT patient_id FROM dbo.v_patient_identity_members WHERE canonical_patient_id=@patient_id)
      AND status<>'RESOLVED' ORDER BY created_at_utc DESC;
    COMMIT TRANSACTION;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_create_patient_portal_account
    @actor_user_id bigint,
    @branch_id bigint,
    @patient_id bigint,
    @username nvarchar(80),
    @email varchar(254) = NULL,
    @phone varchar(20) = NULL,
    @password_hash varchar(255),
    @relationship_type varchar(20) = 'SELF',
    @user_id bigint OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    EXEC dbo.sp_assert_permission @actor_user_id, 'USERS_MANAGE', @branch_id;
    IF LEN(@password_hash) < 40 THROW 53015, N'password_hash phải là hash mạnh do backend tạo.', 1;

    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @display_name nvarchar(200);
        SELECT @display_name = full_name FROM dbo.patients WITH (UPDLOCK, HOLDLOCK)
        WHERE patient_id = @patient_id AND status = 'ACTIVE';
        IF @display_name IS NULL THROW 53016, N'Bệnh nhân không tồn tại hoặc không hoạt động.', 1;

        INSERT dbo.users (username, email, phone, password_hash, display_name, status)
        VALUES (@username, @email, @phone, @password_hash, @display_name, 'ACTIVE');
        SET @user_id = SCOPE_IDENTITY();

        INSERT dbo.user_roles (user_id, role_id, branch_id, granted_by_user_id, is_active)
        SELECT @user_id, role_id, NULL, @actor_user_id, 1
        FROM dbo.roles WHERE role_code = 'PATIENT';

        INSERT dbo.user_patient_access
            (user_id, patient_id, relationship_type, status, is_booking_allowed,
             verified_by_user_id, verified_branch_id, verified_at_utc)
        VALUES
            (@user_id, @patient_id, @relationship_type, 'ACTIVE', 1,
             @actor_user_id, @branch_id, SYSUTCDATETIME());

        DECLARE @portal_entity_id varchar(100) = CONVERT(varchar(100), @user_id);
        DECLARE @portal_audit_json nvarchar(max) = CONCAT(N'{"patient_id":', @patient_id, N'}');
        EXEC dbo.sp_write_audit
            @actor_user_id, @branch_id, 'PATIENT_PORTAL_ACCOUNT_CREATED', 'USER',
            @portal_entity_id, NULL, @portal_audit_json;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_link_user_patient
    @actor_user_id bigint,
    @branch_id bigint,
    @portal_user_id bigint,
    @patient_id bigint,
    @relationship_type varchar(20),
    @is_booking_allowed bit = 1
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    EXEC dbo.sp_assert_permission @actor_user_id, 'PATIENTS_MANAGE', @branch_id;

    BEGIN TRY
        BEGIN TRANSACTION;
        IF NOT EXISTS (SELECT 1 FROM dbo.users WHERE user_id = @portal_user_id AND status = 'ACTIVE')
            THROW 53017, N'Tài khoản cổng bệnh nhân không hợp lệ.', 1;
        IF NOT EXISTS (SELECT 1 FROM dbo.patients WHERE patient_id = @patient_id AND status = 'ACTIVE')
            THROW 53018, N'Bệnh nhân không hợp lệ.', 1;
        IF EXISTS (SELECT 1 FROM dbo.user_patient_access WITH (UPDLOCK,HOLDLOCK)
                   WHERE user_id = @portal_user_id AND patient_id = @patient_id)
            THROW 53019, N'Quan hệ tài khoản-bệnh nhân đã tồn tại.', 1;

        INSERT dbo.user_patient_access
            (user_id, patient_id, relationship_type, status, is_booking_allowed,
             verified_by_user_id, verified_branch_id, verified_at_utc)
        VALUES
            (@portal_user_id, @patient_id, @relationship_type, 'ACTIVE',
             @is_booking_allowed, @actor_user_id, @branch_id, SYSUTCDATETIME());

        DECLARE @link_entity_id varchar(100) = CONVERT(varchar(100), @patient_id);
        DECLARE @link_audit_json nvarchar(max) =
            CONCAT(N'{"user_id":', @portal_user_id, N',"relationship":"', @relationship_type, N'"}');
        EXEC dbo.sp_write_audit
            @actor_user_id, @branch_id, 'USER_PATIENT_LINKED', 'PATIENT',
            @link_entity_id, NULL, @link_audit_json;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

/*=============================================================================
  15. COMMAND PROCEDURES - CA LÀM, SLOT VÀ LỊCH HẸN
=============================================================================*/

CREATE OR ALTER PROCEDURE dbo.sp_assert_appointment_access
    @actor_user_id bigint,
    @appointment_id bigint,
    @allow_patient_self bit = 1
AS
BEGIN
    SET NOCOUNT ON;
    EXEC dbo.sp_assert_actor @actor_user_id;

    DECLARE @branch_id bigint, @patient_id bigint, @doctor_only bit = 0;
    SELECT @branch_id = branch_id, @patient_id = patient_id
    FROM dbo.appointments WHERE appointment_id = @appointment_id;
    IF @branch_id IS NULL THROW 53100, N'Lịch hẹn không tồn tại.', 1;

    IF EXISTS (SELECT 1 FROM dbo.user_roles ur JOIN dbo.roles r ON r.role_id = ur.role_id
               WHERE ur.user_id = @actor_user_id AND r.role_code = 'DOCTOR' AND ur.is_active = 1
                 AND ur.valid_from_utc <= SYSUTCDATETIME()
                 AND (ur.valid_to_utc IS NULL OR ur.valid_to_utc > SYSUTCDATETIME())
                 AND (ur.branch_id IS NULL OR ur.branch_id = @branch_id))
       AND NOT EXISTS (SELECT 1 FROM dbo.user_roles ur JOIN dbo.roles r ON r.role_id = ur.role_id
                       WHERE ur.user_id = @actor_user_id AND r.role_code IN ('ADMIN','MANAGER','RECEPTIONIST')
                         AND ur.is_active = 1 AND ur.valid_from_utc <= SYSUTCDATETIME()
                         AND (ur.valid_to_utc IS NULL OR ur.valid_to_utc > SYSUTCDATETIME())
                         AND (ur.branch_id IS NULL OR ur.branch_id = @branch_id))
        SET @doctor_only = 1;

    IF EXISTS
    (
        SELECT 1
        FROM dbo.user_roles ur
        JOIN dbo.roles r ON r.role_id = ur.role_id AND r.is_active = 1
        LEFT JOIN dbo.role_permissions rp ON rp.role_id = r.role_id
        LEFT JOIN dbo.permissions p ON p.permission_id = rp.permission_id
        WHERE ur.user_id = @actor_user_id AND ur.is_active = 1
          AND ur.valid_from_utc <= SYSUTCDATETIME()
          AND (ur.valid_to_utc IS NULL OR ur.valid_to_utc > SYSUTCDATETIME())
          AND (ur.branch_id IS NULL OR ur.branch_id = @branch_id)
          AND (r.role_code = 'ADMIN' OR p.permission_code = 'APPOINTMENTS_MANAGE')
          AND (@doctor_only = 0 OR EXISTS
              (SELECT 1 FROM dbo.appointments a JOIN dbo.doctors d ON d.doctor_id = a.doctor_id
               JOIN dbo.employees emp ON emp.employee_id = d.employee_id
               WHERE a.appointment_id = @appointment_id AND emp.user_id = @actor_user_id))
    )
        RETURN;

    IF @allow_patient_self = 1
       AND EXISTS
       (
           SELECT 1 FROM dbo.user_patient_access
           WHERE user_id = @actor_user_id AND patient_id =
             (SELECT canonical_patient_id FROM dbo.v_patient_identity_members WHERE patient_id=@patient_id)
             AND status = 'ACTIVE' AND is_booking_allowed = 1 AND revoked_at_utc IS NULL
       )
       AND EXISTS
       (
           SELECT 1
           FROM dbo.user_roles ur
           JOIN dbo.roles r ON r.role_id = ur.role_id AND r.is_active = 1
           LEFT JOIN dbo.role_permissions rp ON rp.role_id = r.role_id
           LEFT JOIN dbo.permissions p ON p.permission_id = rp.permission_id
           WHERE ur.user_id = @actor_user_id AND ur.is_active = 1
             AND ur.valid_from_utc <= SYSUTCDATETIME()
             AND (ur.valid_to_utc IS NULL OR ur.valid_to_utc > SYSUTCDATETIME())
             AND (ur.branch_id IS NULL OR ur.branch_id = @branch_id)
             AND (r.role_code = 'ADMIN' OR p.permission_code = 'APPOINTMENTS_SELF')
       )
        RETURN;

    THROW 53101, N'Không có quyền thao tác lịch hẹn này.', 1;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_create_doctor_working_schedule
    @actor_user_id bigint,
    @doctor_id bigint,
    @branch_id bigint,
    @room_id bigint,
    @weekday_iso tinyint,
    @local_start_time time(0),
    @local_end_time time(0),
    @slot_duration_min smallint,
    @effective_from date,
    @effective_to date = NULL,
    @booking_horizon_days smallint = NULL,
    @working_schedule_id bigint OUTPUT,
    @breaks_json nvarchar(max) = NULL,
    @working_schedule_public_id uniqueidentifier = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    EXEC dbo.sp_assert_permission @actor_user_id, 'SCHEDULES_MANAGE', @branch_id;
    IF @weekday_iso NOT BETWEEN 1 AND 7 OR @local_start_time>=@local_end_time
       OR @slot_duration_min NOT BETWEEN 5 AND 480
       OR (@effective_to IS NOT NULL AND @effective_to<@effective_from)
        THROW 53700, N'Ca làm việc có ngày, giờ hoặc thời lượng slot không hợp lệ.', 1;
    IF @breaks_json IS NOT NULL AND ISJSON(@breaks_json)<>1
        THROW 53701, N'Danh sách giờ nghỉ không phải JSON hợp lệ.', 1;

    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @lock_result int;
        DECLARE @resource nvarchar(255) = CONCAT(N'schedule-doctor:', @doctor_id, N':', @weekday_iso);
        EXEC @lock_result = sys.sp_getapplock
            @Resource=@resource, @LockMode='Exclusive', @LockOwner='Transaction', @LockTimeout=10000;
        IF @lock_result < 0 THROW 53102, N'Không thể khóa lịch làm việc của bác sĩ.', 1;
        SET @resource = CONCAT(N'schedule-room:', @room_id, N':', @weekday_iso);
        EXEC @lock_result = sys.sp_getapplock
            @Resource=@resource, @LockMode='Exclusive', @LockOwner='Transaction', @LockTimeout=10000;
        IF @lock_result < 0 THROW 53102, N'Không thể khóa lịch làm việc của phòng.', 1;

        IF NOT EXISTS (
            SELECT 1 FROM dbo.doctors d
            JOIN dbo.employees e ON e.employee_id=d.employee_id AND e.employment_status='ACTIVE'
            JOIN dbo.doctor_branch_assignments a ON a.doctor_id=d.doctor_id AND a.branch_id=@branch_id AND a.is_active=1
            WHERE d.doctor_id=@doctor_id AND d.is_active=1
              AND a.effective_from<=COALESCE(@effective_to,CONVERT(date,'99991231'))
              AND (a.effective_to IS NULL OR a.effective_to>=@effective_from)
        ) THROW 53702, N'Bác sĩ không hoạt động tại chi nhánh trong khoảng hiệu lực.', 1;
        IF NOT EXISTS (SELECT 1 FROM dbo.rooms WHERE room_id=@room_id AND branch_id=@branch_id AND is_active=1)
            THROW 53703, N'Phòng không hoạt động tại chi nhánh đã chọn.', 1;
        IF EXISTS (
            SELECT 1 FROM dbo.doctor_working_schedules w WITH (UPDLOCK,HOLDLOCK)
            WHERE w.is_active=1 AND w.weekday_iso=@weekday_iso
              AND w.doctor_id=@doctor_id
              AND w.local_start_time<@local_end_time AND w.local_end_time>@local_start_time
              AND w.effective_from<=COALESCE(@effective_to,CONVERT(date,'99991231'))
              AND (w.effective_to IS NULL OR w.effective_to>=@effective_from)
        ) THROW 53704, N'Ca làm việc chồng lịch bác sĩ.', 1;
        IF (SELECT COUNT(*) FROM dbo.doctor_working_schedules w WITH (UPDLOCK,HOLDLOCK)
            WHERE w.is_active=1 AND w.weekday_iso=@weekday_iso AND w.room_id=@room_id
              AND w.local_start_time<@local_end_time AND w.local_end_time>@local_start_time
              AND w.effective_from<=COALESCE(@effective_to,CONVERT(date,'99991231'))
              AND (w.effective_to IS NULL OR w.effective_to>=@effective_from))
            >=(SELECT capacity FROM dbo.rooms WHERE room_id=@room_id)
            THROW 53704,N'Phòng đã đủ số bác sĩ theo sức chứa.',1;
        IF EXISTS (
            SELECT 1 FROM OPENJSON(COALESCE(@breaks_json,N'[]')) WITH (
                localStartTime time(0) '$.localStartTime', localEndTime time(0) '$.localEndTime'
            ) b
            WHERE b.localStartTime IS NULL OR b.localEndTime IS NULL
               OR b.localStartTime>=b.localEndTime
               OR b.localStartTime<@local_start_time OR b.localEndTime>@local_end_time
        ) THROW 53705, N'Giờ nghỉ phải nằm trọn trong ca làm việc.', 1;
        IF EXISTS (
            SELECT 1 FROM OPENJSON(COALESCE(@breaks_json,N'[]')) a
            CROSS APPLY OPENJSON(a.value) WITH (
                localStartTime time(0) '$.localStartTime', localEndTime time(0) '$.localEndTime'
            ) av
            JOIN OPENJSON(COALESCE(@breaks_json,N'[]')) b ON TRY_CONVERT(int,a.[key])<TRY_CONVERT(int,b.[key])
            CROSS APPLY OPENJSON(b.value) WITH (
                localStartTime time(0) '$.localStartTime', localEndTime time(0) '$.localEndTime'
            ) bv
            WHERE av.localStartTime<bv.localEndTime AND av.localEndTime>bv.localStartTime
        ) THROW 53706, N'Các khoảng nghỉ trong ca không được chồng nhau.', 1;

        INSERT dbo.doctor_working_schedules
            (doctor_id, branch_id, room_id, weekday_iso, local_start_time, local_end_time,
             slot_duration_min, booking_horizon_days, effective_from, effective_to,
             is_active, workflow_status, created_by_user_id)
        VALUES
            (@doctor_id, @branch_id, @room_id, @weekday_iso, @local_start_time, @local_end_time,
             @slot_duration_min, @booking_horizon_days, @effective_from, @effective_to,
             0, 'PROPOSED', @actor_user_id);
        SET @working_schedule_id = SCOPE_IDENTITY();
        SELECT @working_schedule_public_id=public_id
        FROM dbo.doctor_working_schedules WHERE working_schedule_id=@working_schedule_id;

        INSERT dbo.doctor_schedule_breaks
            (working_schedule_id,local_start_time,local_end_time,break_name)
        SELECT @working_schedule_id,b.localStartTime,b.localEndTime,NULLIF(LTRIM(RTRIM(b.breakName)),N'')
        FROM OPENJSON(COALESCE(@breaks_json,N'[]')) WITH (
            localStartTime time(0) '$.localStartTime',
            localEndTime time(0) '$.localEndTime',
            breakName nvarchar(100) '$.breakName'
        ) b;

        DECLARE @entity_id varchar(100) = CONVERT(varchar(100), @working_schedule_public_id);
        EXEC dbo.sp_write_audit @actor_user_id, @branch_id, 'WORKING_SCHEDULE_PROPOSED',
             'WORKING_SCHEDULE', @entity_id;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_generate_doctor_slots
    @actor_user_id bigint,
    @working_schedule_id bigint,
    @from_date_local date,
    @to_date_local date,
    @created_count int OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    SET @created_count = 0;
    IF @to_date_local < @from_date_local OR DATEDIFF(DAY, @from_date_local, @to_date_local) > 366
        THROW 53103, N'Khoảng ngày sinh slot không hợp lệ hoặc vượt quá 366 ngày.', 1;

    DECLARE
        @doctor_id bigint, @branch_id bigint, @room_id bigint,
        @weekday_iso tinyint, @schedule_start time(0), @schedule_end time(0),
        @slot_duration smallint, @effective_from date, @effective_to date,
        @timezone_name sysname, @horizon smallint, @business_date date;

    SELECT
        @doctor_id = w.doctor_id, @branch_id = w.branch_id, @room_id = w.room_id,
        @weekday_iso = w.weekday_iso, @schedule_start = w.local_start_time,
        @schedule_end = w.local_end_time, @slot_duration = w.slot_duration_min,
        @effective_from = w.effective_from, @effective_to = w.effective_to,
        @timezone_name = b.timezone_name,
        @horizon = COALESCE(w.booking_horizon_days, b.booking_horizon_days)
    FROM dbo.doctor_working_schedules w
    JOIN dbo.branches b ON b.branch_id = w.branch_id
    WHERE w.working_schedule_id = @working_schedule_id AND w.is_active = 1
      AND w.workflow_status = 'PUBLISHED';
    IF @doctor_id IS NULL THROW 53104, N'Ca làm việc không tồn tại hoặc đã ngừng.', 1;
    IF @actor_user_id IS NULL
    BEGIN
        IF IS_MEMBER(N'clinic_job_executor')<>1 AND IS_SRVROLEMEMBER(N'sysadmin')<>1
            THROW 53710,N'Chỉ Scheduler Worker được tự động sinh slot.',1;
    END
    ELSE
        EXEC dbo.sp_assert_permission @actor_user_id, 'SCHEDULES_MANAGE', @branch_id;
    EXEC dbo.sp_get_branch_business_date @branch_id, NULL, @business_date OUTPUT;
    IF @from_date_local < @business_date
        THROW 53105, N'Không sinh slot cho ngày đã qua.', 1;
    IF @from_date_local < @effective_from
        SET @from_date_local = @effective_from;
    IF @effective_to IS NOT NULL AND @to_date_local > @effective_to
        SET @to_date_local = @effective_to;
    IF @to_date_local < @from_date_local RETURN;

    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @lock_result int;
        DECLARE @resource nvarchar(255) = CONCAT(N'slot-generator:', @working_schedule_id);
        EXEC @lock_result = sys.sp_getapplock
            @Resource=@resource, @LockMode='Exclusive', @LockOwner='Transaction', @LockTimeout=15000;
        IF @lock_result < 0 THROW 53106, N'Không thể khóa tác vụ sinh slot.', 1;
        SET @resource=CONCAT(N'slot-room:',@room_id);
        EXEC @lock_result=sys.sp_getapplock @Resource=@resource,@LockMode='Exclusive',
            @LockOwner='Transaction',@LockTimeout=15000;
        IF @lock_result<0 THROW 53106,N'Không thể khóa công suất phòng khi sinh slot.',1;

        DECLARE @work_date date = @from_date_local;
        WHILE @work_date <= @to_date_local
        BEGIN
            IF ((DATEDIFF(DAY, CONVERT(date,'19000101'), @work_date) % 7) + 1) = @weekday_iso
            BEGIN
                DECLARE @slot_start time(0) = @schedule_start;
                WHILE @slot_start < @schedule_end
                BEGIN
                    DECLARE @slot_end time(0) = CONVERT(time(0), DATEADD(MINUTE, @slot_duration, @slot_start));
                    IF @slot_end <= @slot_start OR @slot_end > @schedule_end BREAK;

                    DECLARE @local_start datetime2(0) = DATEADD(MINUTE,
                        DATEDIFF(MINUTE, CONVERT(time(0),'00:00'), @slot_start), CONVERT(datetime2(0), @work_date));
                    DECLARE @local_end datetime2(0) = DATEADD(MINUTE,
                        DATEDIFF(MINUTE, CONVERT(time(0),'00:00'), @slot_end), CONVERT(datetime2(0), @work_date));
                    DECLARE @starts_utc datetime2(3) =
                        CONVERT(datetime2(3), @local_start AT TIME ZONE @timezone_name AT TIME ZONE 'UTC');
                    DECLARE @ends_utc datetime2(3) =
                        CONVERT(datetime2(3), @local_end AT TIME ZONE @timezone_name AT TIME ZONE 'UTC');

                    IF NOT EXISTS
                    (
                        SELECT 1 FROM dbo.doctor_schedule_breaks b
                        WHERE b.working_schedule_id = @working_schedule_id
                          AND b.local_start_time < @slot_end AND b.local_end_time > @slot_start
                    )
                    AND NOT EXISTS
                    (
                        SELECT 1 FROM dbo.clinic_holidays h
                        WHERE h.branch_id = @branch_id AND h.holiday_date = @work_date
                          AND (h.is_closed_all_day = 1
                               OR (h.local_start_time < @slot_end AND h.local_end_time > @slot_start))
                    )
                    AND NOT EXISTS
                    (
                        SELECT 1 FROM dbo.doctor_time_off t
                        WHERE t.doctor_id = @doctor_id
                          AND (t.branch_id IS NULL OR t.branch_id = @branch_id)
                          AND t.status = 'APPROVED'
                          AND t.starts_at_utc < @ends_utc AND t.ends_at_utc > @starts_utc
                    )
                    AND NOT EXISTS
                    (
                        SELECT 1 FROM dbo.appointment_slots s WITH (UPDLOCK,HOLDLOCK)
                        WHERE s.doctor_id = @doctor_id
                          AND s.starts_at_utc < @ends_utc AND s.ends_at_utc > @starts_utc
                    )
                    AND (SELECT COUNT(*) FROM dbo.appointment_slots s WITH (UPDLOCK,HOLDLOCK)
                         WHERE s.room_id=@room_id AND s.status<>'CANCELLED'
                           AND s.starts_at_utc<@ends_utc AND s.ends_at_utc>@starts_utc)
                        <(SELECT capacity FROM dbo.rooms WHERE room_id=@room_id)
                    BEGIN
                        INSERT dbo.appointment_slots
                            (working_schedule_id, doctor_id, branch_id, room_id,
                             service_date_local, start_time_local, end_time_local,
                             starts_at_utc, ends_at_utc, booking_opens_at_utc,
                             booking_closes_at_utc, status)
                        VALUES
                            (@working_schedule_id, @doctor_id, @branch_id, @room_id,
                             @work_date, @slot_start, @slot_end,
                             @starts_utc, @ends_utc, DATEADD(DAY, -@horizon, @starts_utc),
                             DATEADD(MINUTE, -5, @starts_utc), 'OPEN');
                        SET @created_count += 1;
                    END;
                    SET @slot_start = @slot_end;
                END;
            END;
            SET @work_date = DATEADD(DAY, 1, @work_date);
        END;

        DECLARE @slot_audit_id varchar(100) = CONVERT(varchar(100), @working_schedule_id);
        DECLARE @slot_audit_json nvarchar(max) = CONCAT(
            N'{"from":"', CONVERT(char(10), @from_date_local, 23),
            N'","to":"', CONVERT(char(10), @to_date_local, 23),
            N'","created":', @created_count, N'}');
        EXEC dbo.sp_write_audit @actor_user_id, @branch_id, 'APPOINTMENT_SLOTS_GENERATED',
             'WORKING_SCHEDULE', @slot_audit_id, NULL, @slot_audit_json;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_book_appointment
    @actor_user_id bigint,
    @patient_id bigint,
    @slot_id bigint,
    @service_id bigint,
    @booking_channel varchar(20),
    @chief_complaint nvarchar(1000) = NULL,
    @patient_note nvarchar(1000) = NULL,
    @idempotency_key uniqueidentifier,
    @appointment_id bigint OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF @booking_channel NOT IN ('ONLINE','PHONE','COUNTER')
        THROW 53107, N'Kênh đặt lịch không hợp lệ.', 1;

    DECLARE @branch_id bigint;
    SELECT @branch_id = branch_id FROM dbo.appointment_slots WHERE slot_id = @slot_id;
    IF @branch_id IS NULL THROW 53108, N'Slot không tồn tại.', 1;

    IF @booking_channel = 'ONLINE'
    BEGIN
        EXEC dbo.sp_assert_permission @actor_user_id, 'APPOINTMENTS_SELF', @branch_id;
        IF NOT EXISTS
        (
            SELECT 1 FROM dbo.user_patient_access
            WHERE user_id = @actor_user_id AND patient_id = @patient_id
              AND status = 'ACTIVE' AND is_booking_allowed = 1 AND revoked_at_utc IS NULL
        )
            THROW 53109, N'Tài khoản không được phép đặt lịch cho bệnh nhân này.', 1;
    END
    ELSE
        EXEC dbo.sp_assert_permission @actor_user_id, 'APPOINTMENTS_MANAGE', @branch_id;

    DECLARE @request_hash binary(32) = HASHBYTES('SHA2_256', CONCAT(
        @patient_id, '|', @slot_id, '|', @service_id, '|', @booking_channel, '|',
        COALESCE(@chief_complaint,N''), '|', COALESCE(@patient_note,N'')));

    BEGIN TRY
        BEGIN TRANSACTION;

        DECLARE @old_hash binary(32), @old_status varchar(20), @old_resource_id bigint;
        SELECT @old_hash = request_hash, @old_status = status, @old_resource_id = resource_id
        FROM dbo.idempotency_requests WITH (UPDLOCK,HOLDLOCK)
        WHERE actor_user_id = @actor_user_id AND operation_code = 'BOOK_APPOINTMENT'
          AND idempotency_key = @idempotency_key;
        IF @old_hash IS NOT NULL
        BEGIN
            IF @old_hash <> @request_hash
                THROW 53110, N'Idempotency key đã được dùng với payload khác.', 1;
            IF @old_status = 'COMPLETED'
            BEGIN
                SET @appointment_id = @old_resource_id;
                COMMIT TRANSACTION;
                RETURN;
            END;
            THROW 53111, N'Yêu cầu cùng idempotency key đang được xử lý.', 1;
        END;

        INSERT dbo.idempotency_requests
            (actor_user_id, operation_code, idempotency_key, request_hash, status, expires_at_utc)
        VALUES
            (@actor_user_id, 'BOOK_APPOINTMENT', @idempotency_key, @request_hash,
             'PROCESSING', DATEADD(DAY, 1, SYSUTCDATETIME()));

        DECLARE
            @doctor_id bigint, @room_id bigint, @slot_status varchar(20),
            @starts_utc datetime2(3), @ends_utc datetime2(3),
            @booking_opens datetime2(3), @booking_closes datetime2(3),
            @service_date date, @hold_minutes smallint;

        SELECT
            @doctor_id = s.doctor_id, @branch_id = s.branch_id, @room_id = s.room_id,
            @slot_status = s.status, @starts_utc = s.starts_at_utc, @ends_utc = s.ends_at_utc,
            @booking_opens = s.booking_opens_at_utc, @booking_closes = s.booking_closes_at_utc,
            @service_date = s.service_date_local, @hold_minutes = b.online_hold_minutes
        FROM dbo.appointment_slots s WITH (UPDLOCK,HOLDLOCK)
        JOIN dbo.branches b ON b.branch_id = s.branch_id
        WHERE s.slot_id = @slot_id;

        DECLARE @expired_on_slot TABLE(public_id uniqueidentifier NOT NULL);
        UPDATE dbo.appointments
           SET status = 'EXPIRED', occupies_slot = 0, hold_expires_at_utc = NULL,
               updated_at_utc = SYSUTCDATETIME()
        OUTPUT inserted.public_id INTO @expired_on_slot(public_id)
         WHERE slot_id = @slot_id AND status = 'PENDING'
           AND hold_expires_at_utc <= SYSUTCDATETIME();

        INSERT dbo.outbox_events(aggregate_type,aggregate_id,event_type,payload_json)
        SELECT 'APPOINTMENT',CONVERT(varchar(36),public_id),'APPOINTMENT_EXPIRED',
               CONCAT(N'{"appointmentPublicId":"',CONVERT(varchar(36),public_id),N'"}')
        FROM @expired_on_slot;

        IF @slot_status IN ('BLOCKED','CANCELLED')
           OR EXISTS (SELECT 1 FROM dbo.appointment_slots WHERE slot_id=@slot_id AND walk_in_encounter_id IS NOT NULL)
           OR EXISTS (SELECT 1 FROM dbo.appointments WITH (UPDLOCK,HOLDLOCK)
                      WHERE slot_id = @slot_id AND occupies_slot = 1)
            THROW 53112, N'Slot đã được giữ/đặt hoặc không còn khả dụng.', 1;
        IF SYSUTCDATETIME() < @booking_opens OR SYSUTCDATETIME() >= @booking_closes
            THROW 53113, N'Ngoài cửa sổ cho phép đặt lịch.', 1;
        DECLARE @hold_expires_utc datetime2(3)=DATEADD(MINUTE,@hold_minutes,SYSUTCDATETIME());
        IF @hold_expires_utc>@booking_closes SET @hold_expires_utc=@booking_closes;
        IF NOT EXISTS (SELECT 1 FROM dbo.patients WITH (UPDLOCK,HOLDLOCK)
                       WHERE patient_id = @patient_id AND status = 'ACTIVE')
            THROW 53114, N'Bệnh nhân không tồn tại hoặc không hoạt động.', 1;
        IF @booking_channel = 'ONLINE'
           AND NOT EXISTS (SELECT 1 FROM dbo.doctors WHERE doctor_id = @doctor_id
                           AND is_active = 1 AND accepts_online_booking = 1)
            THROW 53115, N'Bác sĩ không nhận đặt lịch online.', 1;
        IF NOT EXISTS (SELECT 1 FROM dbo.services WHERE service_id = @service_id AND is_active = 1)
           OR NOT EXISTS (SELECT 1 FROM dbo.doctor_services
                          WHERE doctor_id = @doctor_id AND service_id = @service_id AND is_active = 1)
           OR NOT EXISTS (SELECT 1 FROM dbo.doctor_branch_assignments
                          WHERE doctor_id=@doctor_id AND branch_id=@branch_id AND is_active=1
                            AND effective_from<=@service_date
                            AND (effective_to IS NULL OR effective_to>=@service_date))
           OR NOT EXISTS (SELECT 1 FROM dbo.service_branch_prices
                          WHERE branch_id=@branch_id AND service_id=@service_id AND is_available=1
                            AND effective_from<=@service_date
                            AND (effective_to IS NULL OR effective_to>=@service_date))
           OR NOT EXISTS (SELECT 1 FROM dbo.rooms WHERE room_id=@room_id AND branch_id=@branch_id AND is_active=1)
           OR EXISTS (SELECT 1 FROM dbo.services svc CROSS JOIN dbo.rooms r
                      WHERE svc.service_id=@service_id AND r.room_id=@room_id
                        AND svc.service_type IN ('CONSULTATION','LAB','IMAGING','PROCEDURE','VACCINATION')
                        AND r.room_type <> CASE WHEN svc.service_type='VACCINATION' THEN 'PROCEDURE' ELSE svc.service_type END)
           OR NOT EXISTS (SELECT 1 FROM dbo.branches WHERE branch_id=@branch_id AND is_active=1)
            THROW 53116, N'Dịch vụ không hợp lệ hoặc bác sĩ không thực hiện dịch vụ.', 1;
        IF NOT EXISTS
        (
            SELECT 1 FROM dbo.doctor_services ds JOIN dbo.services svc ON svc.service_id=ds.service_id
            WHERE ds.doctor_id=@doctor_id AND ds.service_id=@service_id
              AND COALESCE(ds.custom_duration_min,svc.default_duration_min)<=DATEDIFF(MINUTE,@starts_utc,@ends_utc)
        ) THROW 53116,N'Thời lượng dịch vụ dài hơn slot; vui lòng chọn giờ khác.',1;
        IF EXISTS
        (
            SELECT 1 FROM dbo.appointments WITH (UPDLOCK,HOLDLOCK)
            WHERE patient_id = @patient_id AND occupies_slot = 1
              AND scheduled_start_utc < @ends_utc AND scheduled_end_utc > @starts_utc
        )
            THROW 53117, N'Bệnh nhân đã có lịch chồng thời gian.', 1;

        DECLARE @appointment_code varchar(40);
        EXEC dbo.sp_next_document_number
            @branch_id, 'APPOINTMENT', @service_date, 'LH', @appointment_code OUTPUT;

        IF @booking_channel = 'ONLINE'
        BEGIN
            INSERT dbo.appointments
                (appointment_code, branch_id, slot_id, patient_id, doctor_id, service_id,
                 booking_channel, status, scheduled_start_utc, scheduled_end_utc,
                 hold_expires_at_utc, chief_complaint, patient_note, booked_by_user_id, occupies_slot)
            VALUES
                (@appointment_code, @branch_id, @slot_id, @patient_id, @doctor_id, @service_id,
                 @booking_channel, 'PENDING', @starts_utc, @ends_utc,
                 @hold_expires_utc, @chief_complaint,
                 @patient_note, @actor_user_id, 1);
        END
        ELSE
        BEGIN
            INSERT dbo.appointments
                (appointment_code, branch_id, slot_id, patient_id, doctor_id, service_id,
                 booking_channel, status, scheduled_start_utc, scheduled_end_utc,
                 hold_expires_at_utc, chief_complaint, patient_note, booked_by_user_id,
                 confirmed_by_user_id, confirmed_at_utc, occupies_slot)
            VALUES
                (@appointment_code, @branch_id, @slot_id, @patient_id, @doctor_id, @service_id,
                 @booking_channel, 'CONFIRMED', @starts_utc, @ends_utc,
                 NULL, @chief_complaint, @patient_note, @actor_user_id,
                 @actor_user_id, SYSUTCDATETIME(), 1);
        END;
        SET @appointment_id = SCOPE_IDENTITY();
        DECLARE @appointment_public_id uniqueidentifier;
        SELECT @appointment_public_id=public_id FROM dbo.appointments WHERE appointment_id=@appointment_id;

        UPDATE dbo.idempotency_requests
           SET status = 'COMPLETED', resource_type = 'APPOINTMENT',
               resource_id = @appointment_id,
               response_json = CONCAT(N'{"appointment_id":', @appointment_id, N'}'),
               completed_at_utc = SYSUTCDATETIME()
         WHERE actor_user_id = @actor_user_id AND operation_code = 'BOOK_APPOINTMENT'
           AND idempotency_key = @idempotency_key;

        INSERT dbo.outbox_events (aggregate_type, aggregate_id, event_type, payload_json)
        VALUES ('APPOINTMENT', CONVERT(varchar(36), @appointment_public_id),
                'APPOINTMENT_CREATED', CONCAT(N'{"appointmentPublicId":"',CONVERT(varchar(36),@appointment_public_id),N'"}'));

        DECLARE @booking_entity_id varchar(100) = CONVERT(varchar(36), @appointment_public_id);
        DECLARE @booking_json nvarchar(max) = CONCAT(N'{"channel":"', @booking_channel,
                                                      N'","slot_id":', @slot_id, N'}');
        EXEC dbo.sp_write_audit @actor_user_id, @branch_id, 'APPOINTMENT_BOOKED',
             'APPOINTMENT', @booking_entity_id, NULL, @booking_json;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_confirm_appointment
    @actor_user_id bigint,
    @appointment_id bigint
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @branch_id bigint;
    SELECT @branch_id = branch_id FROM dbo.appointments WHERE appointment_id = @appointment_id;
    EXEC dbo.sp_assert_permission @actor_user_id, 'APPOINTMENTS_MANAGE', @branch_id;

    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @status varchar(20), @hold_expires datetime2(3);
        SELECT @status = status, @hold_expires = hold_expires_at_utc
        FROM dbo.appointments WITH (UPDLOCK,HOLDLOCK)
        WHERE appointment_id = @appointment_id;
        IF @status IS NULL THROW 53118, N'Lịch hẹn không tồn tại.', 1;
        IF @status = 'CONFIRMED'
        BEGIN COMMIT TRANSACTION; RETURN; END;
        IF @status <> 'PENDING' THROW 53119, N'Chỉ xác nhận lịch đang PENDING.', 1;

        IF @hold_expires <= SYSUTCDATETIME()
        BEGIN
            UPDATE dbo.appointments
               SET status = 'EXPIRED', occupies_slot = 0, hold_expires_at_utc = NULL,
                   updated_at_utc = SYSUTCDATETIME()
             WHERE appointment_id = @appointment_id;
            DECLARE @expired_public_id uniqueidentifier=(SELECT public_id FROM dbo.appointments WHERE appointment_id=@appointment_id);
            INSERT dbo.outbox_events(aggregate_type,aggregate_id,event_type,payload_json)
            VALUES('APPOINTMENT',CONVERT(varchar(36),@expired_public_id),'APPOINTMENT_EXPIRED',
                   CONCAT(N'{"appointmentPublicId":"',CONVERT(varchar(36),@expired_public_id),N'"}'));
            DECLARE @expired_entity varchar(100) = CONVERT(varchar(36), @expired_public_id);
            EXEC dbo.sp_write_audit @actor_user_id, @branch_id, 'APPOINTMENT_EXPIRED',
                 'APPOINTMENT', @expired_entity;
            COMMIT TRANSACTION;
            RETURN;
        END;

        UPDATE dbo.appointments
           SET status = 'CONFIRMED', hold_expires_at_utc = NULL,
               confirmed_by_user_id = @actor_user_id, confirmed_at_utc = SYSUTCDATETIME(),
               updated_at_utc = SYSUTCDATETIME()
         WHERE appointment_id = @appointment_id;

        DECLARE @confirm_public_id uniqueidentifier=(SELECT public_id FROM dbo.appointments WHERE appointment_id=@appointment_id);
        INSERT dbo.outbox_events(aggregate_type,aggregate_id,event_type,payload_json)
        VALUES('APPOINTMENT',CONVERT(varchar(36),@confirm_public_id),'APPOINTMENT_CONFIRMED',
               CONCAT(N'{"appointmentPublicId":"',CONVERT(varchar(36),@confirm_public_id),N'"}'));
        DECLARE @confirm_entity varchar(100) = CONVERT(varchar(36), @confirm_public_id);
        EXEC dbo.sp_write_audit @actor_user_id, @branch_id, 'APPOINTMENT_CONFIRMED',
             'APPOINTMENT', @confirm_entity;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_cancel_appointment
    @actor_user_id bigint,
    @appointment_id bigint,
    @reason nvarchar(500)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF NULLIF(LTRIM(RTRIM(@reason)), N'') IS NULL
        THROW 53121, N'Bắt buộc nhập lý do hủy lịch.', 1;
    EXEC dbo.sp_assert_appointment_access @actor_user_id, @appointment_id, 1;

    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @branch_id bigint, @patient_id bigint, @status varchar(20),
                @starts_utc datetime2(3), @deadline int, @is_staff bit = 0;
        SELECT @branch_id = a.branch_id, @patient_id = a.patient_id, @status = a.status,
               @starts_utc = a.scheduled_start_utc, @deadline = b.cancellation_deadline_minutes
        FROM dbo.appointments a WITH (UPDLOCK,HOLDLOCK)
        JOIN dbo.branches b ON b.branch_id = a.branch_id
        WHERE a.appointment_id = @appointment_id;
        IF @status = 'CANCELLED' BEGIN COMMIT TRANSACTION; RETURN; END;
        IF @status NOT IN ('PENDING','CONFIRMED')
            THROW 53122, N'Chỉ được hủy lịch PENDING hoặc CONFIRMED; lịch đã check-in phải hủy lượt khám.', 1;

        IF EXISTS
        (
            SELECT 1 FROM dbo.user_roles ur
            JOIN dbo.roles r ON r.role_id = ur.role_id AND r.is_active=1
            LEFT JOIN dbo.role_permissions rp ON rp.role_id = r.role_id
            LEFT JOIN dbo.permissions p ON p.permission_id = rp.permission_id
            WHERE ur.user_id = @actor_user_id AND ur.is_active = 1
              AND ur.valid_from_utc<=SYSUTCDATETIME()
              AND (ur.valid_to_utc IS NULL OR ur.valid_to_utc>SYSUTCDATETIME())
              AND (ur.branch_id IS NULL OR ur.branch_id = @branch_id)
              AND (r.role_code = 'ADMIN' OR p.permission_code = 'APPOINTMENTS_MANAGE')
        ) SET @is_staff = 1;

        IF @is_staff = 0 AND SYSUTCDATETIME() > DATEADD(MINUTE, -@deadline, @starts_utc)
            THROW 53123, N'Đã quá hạn tự hủy; vui lòng liên hệ phòng khám.', 1;

        UPDATE dbo.appointments
           SET status = 'CANCELLED', occupies_slot = 0, hold_expires_at_utc = NULL,
               cancelled_by_user_id = @actor_user_id, cancelled_at_utc = SYSUTCDATETIME(),
               cancellation_reason = @reason,
               cancellation_source = CASE WHEN @is_staff = 1 THEN 'STAFF' ELSE 'PATIENT' END,
               updated_at_utc = SYSUTCDATETIME()
         WHERE appointment_id = @appointment_id;

        DECLARE @cancel_public_id uniqueidentifier=(SELECT public_id FROM dbo.appointments WHERE appointment_id=@appointment_id);
        INSERT dbo.outbox_events(aggregate_type,aggregate_id,event_type,payload_json)
        VALUES('APPOINTMENT',CONVERT(varchar(36),@cancel_public_id),'APPOINTMENT_CANCELLED',
               CONCAT(N'{"appointmentPublicId":"',CONVERT(varchar(36),@cancel_public_id),N'"}'));
        DECLARE @cancel_entity varchar(100) = CONVERT(varchar(36), @cancel_public_id);
        DECLARE @cancel_json nvarchar(max) = CONCAT(N'{"reason":"', STRING_ESCAPE(@reason,'json'), N'"}');
        EXEC dbo.sp_write_audit @actor_user_id, @branch_id, 'APPOINTMENT_CANCELLED',
             'APPOINTMENT', @cancel_entity, NULL, @cancel_json;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_expire_appointment_holds
    @actor_user_id bigint = NULL,
    @expired_count int OUTPUT,
    @request_id uniqueidentifier = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF @actor_user_id IS NULL
    BEGIN
        IF IS_MEMBER(N'clinic_job_executor')<>1 AND IS_SRVROLEMEMBER(N'sysadmin')<>1
            THROW 53720,N'Chỉ Scheduler Worker được chạy tác vụ hết hạn giữ chỗ.',1;
    END
    ELSE
        EXEC dbo.sp_assert_permission @actor_user_id, 'APPOINTMENTS_EXPIRE', NULL;
    SET @expired_count = 0;

    BEGIN TRY
        IF @request_id IS NOT NULL
            EXEC sys.sp_set_session_context @key=N'request_id',@value=@request_id;
        BEGIN TRANSACTION;
        DECLARE @expired TABLE(appointment_id bigint NOT NULL,public_id uniqueidentifier NOT NULL);
        UPDATE dbo.appointments WITH (UPDLOCK, READPAST)
           SET status = 'EXPIRED', occupies_slot = 0, hold_expires_at_utc = NULL,
               updated_at_utc = SYSUTCDATETIME()
        OUTPUT inserted.appointment_id,inserted.public_id INTO @expired(appointment_id,public_id)
         WHERE status = 'PENDING' AND hold_expires_at_utc <= SYSUTCDATETIME();
        SET @expired_count = @@ROWCOUNT;

        INSERT dbo.outbox_events(aggregate_type,aggregate_id,event_type,payload_json)
        SELECT 'APPOINTMENT',CONVERT(varchar(36),public_id),'APPOINTMENT_EXPIRED',
               CONCAT(N'{"appointmentPublicId":"',CONVERT(varchar(36),public_id),N'"}')
        FROM @expired;

        DECLARE @expire_json nvarchar(max) = CONCAT(N'{"expired_count":', @expired_count, N'}');
        EXEC dbo.sp_write_audit @actor_user_id, NULL, 'APPOINTMENT_HOLDS_EXPIRED',
             'SYSTEM_JOB', 'APPOINTMENT_HOLD_WORKER', NULL, @expire_json;
        COMMIT TRANSACTION;
        IF @request_id IS NOT NULL
            EXEC sys.sp_set_session_context @key=N'request_id',@value=NULL;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
        IF @request_id IS NOT NULL
            EXEC sys.sp_set_session_context @key=N'request_id',@value=NULL;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_reschedule_appointment
    @actor_user_id bigint,
    @appointment_id bigint,
    @new_slot_id bigint,
    @new_service_id bigint = NULL,
    @reason nvarchar(500),
    @idempotency_key uniqueidentifier = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF NULLIF(LTRIM(RTRIM(@reason)), N'') IS NULL
        THROW 53124, N'Bắt buộc nhập lý do đổi lịch.', 1;
    IF @idempotency_key IS NULL THROW 53730,N'Bắt buộc có Idempotency-Key khi đổi lịch.',1;
    EXEC dbo.sp_assert_appointment_access @actor_user_id, @appointment_id, 1;
    DECLARE @request_hash binary(32)=HASHBYTES('SHA2_256',CONCAT(
        @appointment_id,'|',@new_slot_id,'|',COALESCE(CONVERT(varchar(30),@new_service_id),''),'|',@reason));

    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @old_hash binary(32),@old_idempotency_status varchar(20),@old_resource_id bigint;
        SELECT @old_hash=request_hash,@old_idempotency_status=status,@old_resource_id=resource_id
        FROM dbo.idempotency_requests WITH (UPDLOCK,HOLDLOCK)
        WHERE actor_user_id=@actor_user_id AND operation_code='RESCHEDULE_APPOINTMENT'
          AND idempotency_key=@idempotency_key;
        IF @old_hash IS NOT NULL
        BEGIN
            IF @old_hash<>@request_hash THROW 53731,N'Idempotency key đã dùng với nội dung đổi lịch khác.',1;
            IF @old_idempotency_status='COMPLETED' BEGIN COMMIT TRANSACTION; RETURN; END;
            THROW 53732,N'Yêu cầu đổi lịch đang được xử lý.',1;
        END;
        INSERT dbo.idempotency_requests
            (actor_user_id,operation_code,idempotency_key,request_hash,status,expires_at_utc)
        VALUES(@actor_user_id,'RESCHEDULE_APPOINTMENT',@idempotency_key,@request_hash,'PROCESSING',DATEADD(DAY,1,SYSUTCDATETIME()));

        DECLARE @old_slot_id bigint, @old_doctor_id bigint, @old_service_id bigint,
                @patient_id bigint, @branch_id bigint, @status varchar(20), @channel varchar(20),
                @old_start datetime2(3),@deadline int,@is_staff bit=0;
        SELECT @old_slot_id = a.slot_id, @old_doctor_id = a.doctor_id, @old_service_id = a.service_id,
               @patient_id = a.patient_id, @branch_id = a.branch_id, @status = a.status,
               @channel = a.booking_channel,@old_start=a.scheduled_start_utc,
               @deadline=b.cancellation_deadline_minutes
        FROM dbo.appointments a WITH (UPDLOCK,HOLDLOCK)
        JOIN dbo.branches b ON b.branch_id=a.branch_id
        WHERE a.appointment_id = @appointment_id;
        IF @status NOT IN ('PENDING','CONFIRMED')
            THROW 53125, N'Chỉ được đổi lịch PENDING hoặc CONFIRMED.', 1;
        IF @new_slot_id = @old_slot_id
            THROW 53126, N'Slot mới phải khác slot hiện tại.', 1;
        IF @new_service_id IS NULL SET @new_service_id = @old_service_id;
        IF EXISTS(
            SELECT 1 FROM dbo.user_roles ur
            JOIN dbo.roles r ON r.role_id=ur.role_id AND r.is_active=1
            LEFT JOIN dbo.role_permissions rp ON rp.role_id=r.role_id
            LEFT JOIN dbo.permissions p ON p.permission_id=rp.permission_id
            WHERE ur.user_id=@actor_user_id AND ur.is_active=1
              AND ur.valid_from_utc<=SYSUTCDATETIME()
              AND (ur.valid_to_utc IS NULL OR ur.valid_to_utc>SYSUTCDATETIME())
              AND (ur.branch_id IS NULL OR ur.branch_id=@branch_id)
              AND (r.role_code='ADMIN' OR p.permission_code='APPOINTMENTS_MANAGE')
        ) SET @is_staff=1;
        IF @is_staff=0 AND SYSUTCDATETIME()>DATEADD(MINUTE,-@deadline,@old_start)
            THROW 53733,N'Đã quá hạn tự đổi lịch; vui lòng liên hệ phòng khám.',1;

        DECLARE @first_slot bigint = IIF(@old_slot_id < @new_slot_id, @old_slot_id, @new_slot_id);
        DECLARE @second_slot bigint = IIF(@old_slot_id < @new_slot_id, @new_slot_id, @old_slot_id);
        DECLARE @lock_result int, @resource nvarchar(255);
        SET @resource = CONCAT(N'appointment-slot:', @first_slot);
        EXEC @lock_result = sys.sp_getapplock @Resource=@resource, @LockMode='Exclusive',
             @LockOwner='Transaction', @LockTimeout=10000;
        IF @lock_result < 0 THROW 53127, N'Không thể khóa slot thứ nhất.', 1;
        SET @resource = CONCAT(N'appointment-slot:', @second_slot);
        EXEC @lock_result = sys.sp_getapplock @Resource=@resource, @LockMode='Exclusive',
             @LockOwner='Transaction', @LockTimeout=10000;
        IF @lock_result < 0 THROW 53128, N'Không thể khóa slot thứ hai.', 1;

        DECLARE @new_doctor_id bigint, @new_branch_id bigint, @new_status varchar(20),
                @new_start datetime2(3), @new_end datetime2(3),
                @opens datetime2(3), @closes datetime2(3), @hold_minutes smallint;
        SELECT @new_doctor_id = s.doctor_id, @new_branch_id = s.branch_id,
               @new_status = s.status, @new_start = s.starts_at_utc, @new_end = s.ends_at_utc,
               @opens = s.booking_opens_at_utc, @closes = s.booking_closes_at_utc,
               @hold_minutes = b.online_hold_minutes
        FROM dbo.appointment_slots s WITH (UPDLOCK,HOLDLOCK)
        JOIN dbo.branches b ON b.branch_id = s.branch_id
        WHERE s.slot_id = @new_slot_id;
        IF @new_doctor_id IS NULL OR @new_branch_id <> @branch_id
            THROW 53129, N'Slot mới không tồn tại hoặc không cùng chi nhánh.', 1;
        IF @new_status <> 'OPEN'
           OR EXISTS (SELECT 1 FROM dbo.appointment_slots WHERE slot_id=@new_slot_id AND walk_in_encounter_id IS NOT NULL)
           OR EXISTS (SELECT 1 FROM dbo.appointments WITH (UPDLOCK,HOLDLOCK)
                      WHERE slot_id = @new_slot_id AND occupies_slot = 1)
            THROW 53130, N'Slot mới không còn khả dụng.', 1;
        IF SYSUTCDATETIME() < @opens OR SYSUTCDATETIME() >= @closes
            THROW 53131, N'Slot mới ngoài cửa sổ đặt lịch.', 1;
        DECLARE @new_hold_expires_utc datetime2(3)=DATEADD(MINUTE,@hold_minutes,SYSUTCDATETIME());
        IF @new_hold_expires_utc>@closes SET @new_hold_expires_utc=@closes;
        IF NOT EXISTS (SELECT 1 FROM dbo.services WHERE service_id=@new_service_id AND is_active=1)
           OR NOT EXISTS (SELECT 1 FROM dbo.doctor_services
                          WHERE doctor_id = @new_doctor_id AND service_id = @new_service_id AND is_active = 1)
           OR NOT EXISTS (SELECT 1 FROM dbo.doctor_branch_assignments
                          WHERE doctor_id=@new_doctor_id AND branch_id=@branch_id AND is_active=1
                            AND effective_from<=(SELECT service_date_local FROM dbo.appointment_slots WHERE slot_id=@new_slot_id)
                            AND (effective_to IS NULL OR effective_to>=(SELECT service_date_local FROM dbo.appointment_slots WHERE slot_id=@new_slot_id)))
           OR NOT EXISTS (SELECT 1 FROM dbo.service_branch_prices bp
                          JOIN dbo.appointment_slots sl ON sl.slot_id=@new_slot_id
                          WHERE bp.branch_id=@branch_id AND bp.service_id=@new_service_id AND bp.is_available=1
                            AND bp.effective_from<=sl.service_date_local
                            AND (bp.effective_to IS NULL OR bp.effective_to>=sl.service_date_local))
           OR NOT EXISTS (SELECT 1 FROM dbo.appointment_slots sl JOIN dbo.rooms r ON r.room_id=sl.room_id
                          WHERE sl.slot_id=@new_slot_id AND r.branch_id=@branch_id AND r.is_active=1)
           OR EXISTS (SELECT 1 FROM dbo.appointment_slots sl JOIN dbo.rooms r ON r.room_id=sl.room_id
                      CROSS JOIN dbo.services svc
                      WHERE sl.slot_id=@new_slot_id AND svc.service_id=@new_service_id
                        AND svc.service_type IN ('CONSULTATION','LAB','IMAGING','PROCEDURE','VACCINATION')
                        AND r.room_type <> CASE WHEN svc.service_type='VACCINATION' THEN 'PROCEDURE' ELSE svc.service_type END)
           OR NOT EXISTS (SELECT 1 FROM dbo.branches WHERE branch_id=@branch_id AND is_active=1)
            THROW 53132, N'Bác sĩ mới không thực hiện dịch vụ đã chọn.', 1;
        IF NOT EXISTS
        (
            SELECT 1 FROM dbo.doctor_services ds JOIN dbo.services svc ON svc.service_id=ds.service_id
            WHERE ds.doctor_id=@new_doctor_id AND ds.service_id=@new_service_id
              AND COALESCE(ds.custom_duration_min,svc.default_duration_min)<=DATEDIFF(MINUTE,@new_start,@new_end)
        ) THROW 53132,N'Thời lượng dịch vụ dài hơn slot mới; vui lòng chọn giờ khác.',1;
        IF @is_staff=0 AND NOT EXISTS(
            SELECT 1 FROM dbo.doctors d
            JOIN dbo.service_branch_prices bp ON bp.service_id=@new_service_id AND bp.branch_id=@branch_id
            JOIN dbo.appointment_slots sl ON sl.slot_id=@new_slot_id
            WHERE d.doctor_id=@new_doctor_id AND d.is_active=1 AND d.accepts_online_booking=1
              AND bp.is_available=1 AND bp.effective_from<=sl.service_date_local
              AND (bp.effective_to IS NULL OR bp.effective_to>=sl.service_date_local)
        ) THROW 53734,N'Slot hoặc dịch vụ mới không cho phép đặt online.',1;
        IF EXISTS
        (
            SELECT 1 FROM dbo.appointments WITH (UPDLOCK,HOLDLOCK)
            WHERE appointment_id <> @appointment_id AND patient_id = @patient_id
              AND occupies_slot = 1 AND scheduled_start_utc < @new_end
              AND scheduled_end_utc > @new_start
        )
            THROW 53133, N'Bệnh nhân có lịch khác chồng với slot mới.', 1;

        UPDATE dbo.appointments
           SET slot_id = @new_slot_id, doctor_id = @new_doctor_id,
               service_id = @new_service_id, scheduled_start_utc = @new_start,
               scheduled_end_utc = @new_end,
               hold_expires_at_utc = CASE WHEN @status = 'PENDING'
                                          THEN @new_hold_expires_utc END,
               updated_at_utc = SYSUTCDATETIME()
         WHERE appointment_id = @appointment_id;

        UPDATE dbo.idempotency_requests SET status='COMPLETED',resource_type='APPOINTMENT',
            resource_id=@appointment_id,response_json=CONCAT(N'{"appointment_id":',@appointment_id,N'}'),
            completed_at_utc=SYSUTCDATETIME()
        WHERE actor_user_id=@actor_user_id AND operation_code='RESCHEDULE_APPOINTMENT'
          AND idempotency_key=@idempotency_key;

        INSERT dbo.appointment_reschedule_history
            (appointment_id, old_slot_id, new_slot_id, old_doctor_id, new_doctor_id,
             old_service_id, new_service_id, reason, changed_by_user_id, request_id)
        VALUES
            (@appointment_id, @old_slot_id, @new_slot_id, @old_doctor_id, @new_doctor_id,
             @old_service_id, @new_service_id, @reason, @actor_user_id,
             TRY_CONVERT(uniqueidentifier, SESSION_CONTEXT(N'request_id')));

        DECLARE @reschedule_public_id uniqueidentifier=(SELECT public_id FROM dbo.appointments WHERE appointment_id=@appointment_id);
        DECLARE @old_slot_public_id uniqueidentifier=(SELECT public_id FROM dbo.appointment_slots WHERE slot_id=@old_slot_id);
        DECLARE @new_slot_public_id uniqueidentifier=(SELECT public_id FROM dbo.appointment_slots WHERE slot_id=@new_slot_id);
        INSERT dbo.outbox_events(aggregate_type,aggregate_id,event_type,payload_json)
        VALUES('APPOINTMENT',CONVERT(varchar(36),@reschedule_public_id),'APPOINTMENT_RESCHEDULED',
               CONCAT(N'{"appointmentPublicId":"',CONVERT(varchar(36),@reschedule_public_id),
                      N'","oldSlotPublicId":"',CONVERT(varchar(36),@old_slot_public_id),
                      N'","newSlotPublicId":"',CONVERT(varchar(36),@new_slot_public_id),N'"}'));
        DECLARE @reschedule_entity varchar(100) = CONVERT(varchar(36), @reschedule_public_id);
        DECLARE @reschedule_json nvarchar(max) = CONCAT(N'{"oldSlotPublicId":"',CONVERT(varchar(36),@old_slot_public_id),
            N'","newSlotPublicId":"',CONVERT(varchar(36),@new_slot_public_id), N'","reason":"', STRING_ESCAPE(@reason,'json'), N'"}');
        EXEC dbo.sp_write_audit @actor_user_id, @branch_id, 'APPOINTMENT_RESCHEDULED',
             'APPOINTMENT', @reschedule_entity, NULL, @reschedule_json;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_mark_appointment_no_show
    @actor_user_id bigint,
    @appointment_id bigint,
    @reason nvarchar(500) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @branch_id bigint;
    SELECT @branch_id = branch_id FROM dbo.appointments WHERE appointment_id = @appointment_id;
    EXEC dbo.sp_assert_permission @actor_user_id, 'APPOINTMENTS_MANAGE', @branch_id;

    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @status varchar(20), @ends_at_utc datetime2(3);
        SELECT @status = status, @ends_at_utc = scheduled_end_utc
        FROM dbo.appointments WITH (UPDLOCK,HOLDLOCK) WHERE appointment_id = @appointment_id;
        IF @status = 'NO_SHOW' BEGIN COMMIT TRANSACTION; RETURN; END;
        IF @status <> 'CONFIRMED' THROW 53134, N'Chỉ đánh dấu NO_SHOW cho lịch đã xác nhận.', 1;
        IF SYSUTCDATETIME() < @ends_at_utc THROW 53135, N'Chưa qua giờ kết thúc dự kiến của lịch.', 1;
        IF EXISTS (SELECT 1 FROM dbo.reception_arrivals WITH (UPDLOCK,HOLDLOCK)
                   WHERE appointment_id=@appointment_id AND status IN ('WAITING','CALLED','REGISTERED'))
            THROW 53136,N'Bệnh nhân đã đến và nhận số; không thể đánh dấu vắng mặt.',1;

        UPDATE dbo.appointments
           SET status = 'NO_SHOW', occupies_slot = 0, internal_note = COALESCE(@reason, internal_note),
               updated_at_utc = SYSUTCDATETIME()
         WHERE appointment_id = @appointment_id;
        DECLARE @no_show_public_id uniqueidentifier=(SELECT public_id FROM dbo.appointments WHERE appointment_id=@appointment_id);
        INSERT dbo.outbox_events(aggregate_type,aggregate_id,event_type,payload_json)
        VALUES('APPOINTMENT',CONVERT(varchar(36),@no_show_public_id),'APPOINTMENT_NO_SHOW',
               CONCAT(N'{"appointmentPublicId":"',CONVERT(varchar(36),@no_show_public_id),N'"}'));
        DECLARE @entity_id varchar(100) = CONVERT(varchar(36), @no_show_public_id);
        EXEC dbo.sp_write_audit @actor_user_id, @branch_id, 'APPOINTMENT_NO_SHOW',
             'APPOINTMENT', @entity_id;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_get_scheduling
    @actor_user_id bigint,
    @branch_public_id uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @branch_id bigint=(SELECT branch_id FROM dbo.branches WHERE public_id=@branch_public_id AND is_active=1);
    IF @branch_id IS NULL THROW 53740,N'Chi nhánh không tồn tại hoặc đã ngừng hoạt động.',1;
    EXEC dbo.sp_assert_permission @actor_user_id,'SCHEDULES_MANAGE',@branch_id;

    SELECT CONVERT(varchar(36),b.public_id) AS publicId,b.branch_code AS code,b.branch_name AS name,
           b.timezone_name AS timezoneName,b.booking_horizon_days AS bookingHorizonDays
    FROM dbo.branches b WHERE b.branch_id=@branch_id;
    SELECT CONVERT(varchar(36),d.public_id) AS publicId,e.full_name AS fullName,
           d.default_slot_minutes AS defaultSlotMinutes,d.accepts_online_booking AS acceptsOnlineBooking
    FROM dbo.doctors d
    JOIN dbo.employees e ON e.employee_id=d.employee_id AND e.employment_status='ACTIVE'
    WHERE d.is_active=1 AND EXISTS(
        SELECT 1 FROM dbo.doctor_branch_assignments a
        WHERE a.doctor_id=d.doctor_id AND a.branch_id=@branch_id AND a.is_active=1
          AND a.effective_from<=CONVERT(date,(SYSUTCDATETIME() AT TIME ZONE 'UTC') AT TIME ZONE
                                      (SELECT timezone_name FROM dbo.branches WHERE branch_id=@branch_id))
          AND (a.effective_to IS NULL OR a.effective_to>=CONVERT(date,(SYSUTCDATETIME() AT TIME ZONE 'UTC') AT TIME ZONE
                                      (SELECT timezone_name FROM dbo.branches WHERE branch_id=@branch_id))))
    ORDER BY e.full_name;
    SELECT CONVERT(varchar(36),public_id) AS publicId,room_code AS code,room_name AS name,room_type AS type
    FROM dbo.rooms WHERE branch_id=@branch_id AND is_active=1 ORDER BY room_name;
    SELECT CONVERT(varchar(36),w.public_id) AS publicId,CONVERT(varchar(36),d.public_id) AS doctorPublicId,
           e.full_name AS doctorName,CONVERT(varchar(36),r.public_id) AS roomPublicId,r.room_name AS roomName,
           w.weekday_iso AS weekdayIso,CONVERT(char(5),w.local_start_time,108) AS localStartTime,
           CONVERT(char(5),w.local_end_time,108) AS localEndTime,w.slot_duration_min AS slotDurationMinutes,
           w.booking_horizon_days AS bookingHorizonDays,w.effective_from AS effectiveFrom,
           w.effective_to AS effectiveTo,w.is_active AS isActive,w.workflow_status AS workflowStatus,
           w.decision_note AS decisionNote,w.row_ver AS rowVersion,
           JSON_QUERY(COALESCE((SELECT CONVERT(char(5),br.local_start_time,108) AS localStartTime,
               CONVERT(char(5),br.local_end_time,108) AS localEndTime,br.break_name AS breakName
               FROM dbo.doctor_schedule_breaks br WHERE br.working_schedule_id=w.working_schedule_id
               ORDER BY br.local_start_time FOR JSON PATH),N'[]')) AS breaksJson,
           (SELECT COUNT(*) FROM dbo.appointment_slots sl WHERE sl.working_schedule_id=w.working_schedule_id) AS slotCount
    FROM dbo.doctor_working_schedules w
    JOIN dbo.doctors d ON d.doctor_id=w.doctor_id
    JOIN dbo.employees e ON e.employee_id=d.employee_id
    JOIN dbo.rooms r ON r.room_id=w.room_id
    WHERE w.branch_id=@branch_id
    ORDER BY w.is_active DESC,w.weekday_iso,w.local_start_time,e.full_name;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_list_schedule_slots_by_date
    @actor_user_id bigint,
    @branch_public_id uniqueidentifier,
    @service_date_local date
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @branch_id bigint = (SELECT branch_id FROM dbo.branches WHERE public_id=@branch_public_id AND is_active=1);
    IF @branch_id IS NULL THROW 53740,N'Chi nhánh không tồn tại hoặc đã ngừng hoạt động.',1;
    EXEC dbo.sp_assert_permission @actor_user_id,'SCHEDULES_MANAGE',@branch_id;

    SELECT CONVERT(varchar(36),s.public_id) AS publicId,
           CONVERT(varchar(36),w.public_id) AS schedulePublicId,
           CONVERT(varchar(36),d.public_id) AS doctorPublicId,
           e.full_name AS doctorName,
           CONVERT(varchar(36),r.public_id) AS roomPublicId,
           r.room_name AS roomName,
           s.service_date_local AS serviceDateLocal,
           CONVERT(char(5),s.start_time_local,108) AS startTimeLocal,
           CONVERT(char(5),s.end_time_local,108) AS endTimeLocal,
           s.status,
           s.blocked_reason AS blockedReason
    FROM dbo.appointment_slots s
    JOIN dbo.doctor_working_schedules w ON w.working_schedule_id=s.working_schedule_id
    JOIN dbo.doctors d ON d.doctor_id=s.doctor_id
    JOIN dbo.employees e ON e.employee_id=d.employee_id
    JOIN dbo.rooms r ON r.room_id=s.room_id
    WHERE s.branch_id=@branch_id AND s.service_date_local=@service_date_local
    ORDER BY s.start_time_local,e.full_name,r.room_name;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_add_patient_allergy
    @actor_user_id bigint,@branch_id bigint,@patient_public_id uniqueidentifier,
    @allergen_name nvarchar(200),@allergy_type varchar(20),@severity varchar(20),
    @reaction nvarchar(500)=NULL,@noted_at date=NULL,
    @allergy_public_id uniqueidentifier OUTPUT
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    SET @allergen_name=TRIM(@allergen_name);
    IF @allergen_name IS NULL OR LEN(@allergen_name)<2 OR
       @allergy_type IS NULL OR @allergy_type NOT IN ('DRUG','FOOD','ENVIRONMENT','OTHER') OR
       @severity IS NULL OR @severity NOT IN ('MILD','MODERATE','SEVERE','UNKNOWN')
        THROW 53638,N'Dữ liệu dị ứng không hợp lệ.',1;
    DECLARE @business_date date;
    EXEC dbo.sp_get_branch_business_date @branch_id,NULL,@business_date OUTPUT;
    IF @noted_at>@business_date THROW 53638,N'Ngày ghi nhận dị ứng không được ở tương lai.',1;
    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @patient_id bigint,@allergen_id bigint=NULL;
        EXEC dbo.sp_clinic_assert_patient_care @actor_user_id,@branch_id,@patient_public_id,@patient_id OUTPUT;
        IF EXISTS(SELECT 1 FROM dbo.patient_allergies WITH (UPDLOCK,HOLDLOCK)
            WHERE patient_id IN (SELECT patient_id FROM dbo.v_patient_identity_members
                                 WHERE canonical_patient_id=@patient_id)
              AND allergy_type=@allergy_type AND allergen_name=@allergen_name AND is_active=1)
            THROW 53639,N'Dị ứng đang hiệu lực đã tồn tại.',1;
        IF @allergy_type='DRUG'
        BEGIN
            SELECT @allergen_id=allergen_id FROM dbo.allergens WITH (UPDLOCK,HOLDLOCK)
            WHERE canonical_name=@allergen_name AND allergen_type='DRUG';
            IF @allergen_id IS NULL
            BEGIN
                INSERT dbo.allergens(canonical_name,allergen_type) VALUES(@allergen_name,'DRUG');
                SET @allergen_id=SCOPE_IDENTITY();
            END;
            UPDATE dbo.allergens SET is_active=1 WHERE allergen_id=@allergen_id AND is_active=0;
        END;
        INSERT dbo.patient_allergies(patient_id,allergen_name,allergen_id,allergy_type,severity,
            reaction,noted_at,recorded_by_user_id)
        VALUES(@patient_id,@allergen_name,@allergen_id,@allergy_type,@severity,
            @reaction,@noted_at,@actor_user_id);
        SELECT @allergy_public_id=public_id FROM dbo.patient_allergies WHERE patient_allergy_id=SCOPE_IDENTITY();
        DECLARE @entity_id varchar(100)=CONVERT(varchar(100),@patient_public_id);
        DECLARE @audit_json nvarchar(max)=CONCAT(N'{"allergyPublicId":"',CONVERT(varchar(36),@allergy_public_id),N'"}');
        EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'PATIENT_ALLERGY_ADDED','PATIENT',
            @entity_id=@entity_id,@new_values_json=@audit_json;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH IF XACT_STATE()<>0 ROLLBACK TRANSACTION; THROW; END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_deactivate_patient_allergy
    @actor_user_id bigint,@branch_id bigint,@patient_public_id uniqueidentifier,
    @allergy_public_id uniqueidentifier,@reason nvarchar(500)
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    IF LEN(TRIM(COALESCE(@reason,N'')))<10 THROW 53638,N'Cần lý do tối thiểu 10 ký tự.',1;
    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @patient_id bigint;
        EXEC dbo.sp_clinic_assert_patient_care @actor_user_id,@branch_id,@patient_public_id,@patient_id OUTPUT;
        IF NOT EXISTS(SELECT 1 FROM dbo.patient_allergies WITH (UPDLOCK,HOLDLOCK)
            WHERE patient_id IN (SELECT patient_id FROM dbo.v_patient_identity_members
                                 WHERE canonical_patient_id=@patient_id)
              AND public_id=@allergy_public_id AND is_active=1)
            THROW 53641,N'Không tìm thấy dị ứng đang hiệu lực.',1;
        UPDATE dbo.patient_allergies SET is_active=0
        WHERE patient_id IN (SELECT patient_id FROM dbo.v_patient_identity_members
                             WHERE canonical_patient_id=@patient_id)
          AND public_id=@allergy_public_id;
        DECLARE @entity_id varchar(100)=CONVERT(varchar(100),@patient_public_id);
        DECLARE @audit_json nvarchar(max)=CONCAT(N'{"allergyPublicId":"',CONVERT(varchar(36),@allergy_public_id),
            N'","reason":"',STRING_ESCAPE(TRIM(@reason),'json'),N'"}');
        EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'PATIENT_ALLERGY_DEACTIVATED','PATIENT',
            @entity_id=@entity_id,@new_values_json=@audit_json;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH IF XACT_STATE()<>0 ROLLBACK TRANSACTION; THROW; END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_add_patient_condition
    @actor_user_id bigint,@branch_id bigint,@patient_public_id uniqueidentifier,
    @condition_code varchar(30)=NULL,@condition_name nvarchar(200),@diagnosed_date date=NULL,
    @status varchar(20)='ACTIVE',@notes nvarchar(1000)=NULL,
    @condition_public_id uniqueidentifier OUTPUT
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    SET @condition_name=TRIM(@condition_name);
    IF @condition_name IS NULL OR LEN(@condition_name)<2 OR @status IS NULL OR @status NOT IN ('ACTIVE','CONTROLLED')
        THROW 53638,N'Dữ liệu bệnh nền không hợp lệ.',1;
    DECLARE @business_date date;
    EXEC dbo.sp_get_branch_business_date @branch_id,NULL,@business_date OUTPUT;
    IF @diagnosed_date>@business_date THROW 53638,N'Ngày chẩn đoán không được ở tương lai.',1;
    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @patient_id bigint;
        EXEC dbo.sp_clinic_assert_patient_care @actor_user_id,@branch_id,@patient_public_id,@patient_id OUTPUT;
        IF EXISTS(SELECT 1 FROM dbo.patient_conditions WITH (UPDLOCK,HOLDLOCK)
            WHERE patient_id IN (SELECT patient_id FROM dbo.v_patient_identity_members
                                 WHERE canonical_patient_id=@patient_id)
              AND condition_name=@condition_name AND status<>'RESOLVED')
            THROW 53640,N'Bệnh nền đang hiệu lực đã tồn tại.',1;
        INSERT dbo.patient_conditions(patient_id,condition_code,condition_name,diagnosed_date,
            status,notes,recorded_by_user_id)
        VALUES(@patient_id,@condition_code,@condition_name,@diagnosed_date,@status,@notes,@actor_user_id);
        SELECT @condition_public_id=public_id FROM dbo.patient_conditions WHERE patient_condition_id=SCOPE_IDENTITY();
        DECLARE @entity_id varchar(100)=CONVERT(varchar(100),@patient_public_id);
        DECLARE @audit_json nvarchar(max)=CONCAT(N'{"conditionPublicId":"',CONVERT(varchar(36),@condition_public_id),N'"}');
        EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'PATIENT_CONDITION_ADDED','PATIENT',
            @entity_id=@entity_id,@new_values_json=@audit_json;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH IF XACT_STATE()<>0 ROLLBACK TRANSACTION; THROW; END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_resolve_patient_condition
    @actor_user_id bigint,@branch_id bigint,@patient_public_id uniqueidentifier,
    @condition_public_id uniqueidentifier,@reason nvarchar(500)
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    IF LEN(TRIM(COALESCE(@reason,N'')))<10 THROW 53638,N'Cần lý do tối thiểu 10 ký tự.',1;
    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @patient_id bigint;
        EXEC dbo.sp_clinic_assert_patient_care @actor_user_id,@branch_id,@patient_public_id,@patient_id OUTPUT;
        IF NOT EXISTS(SELECT 1 FROM dbo.patient_conditions WITH (UPDLOCK,HOLDLOCK)
            WHERE patient_id IN (SELECT patient_id FROM dbo.v_patient_identity_members
                                 WHERE canonical_patient_id=@patient_id)
              AND public_id=@condition_public_id AND status<>'RESOLVED')
            THROW 53641,N'Không tìm thấy bệnh nền đang hiệu lực.',1;
        UPDATE dbo.patient_conditions SET status='RESOLVED'
        WHERE patient_id IN (SELECT patient_id FROM dbo.v_patient_identity_members
                             WHERE canonical_patient_id=@patient_id)
          AND public_id=@condition_public_id;
        DECLARE @entity_id varchar(100)=CONVERT(varchar(100),@patient_public_id);
        DECLARE @audit_json nvarchar(max)=CONCAT(N'{"conditionPublicId":"',CONVERT(varchar(36),@condition_public_id),
            N'","reason":"',STRING_ESCAPE(TRIM(@reason),'json'),N'"}');
        EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'PATIENT_CONDITION_RESOLVED','PATIENT',
            @entity_id=@entity_id,@new_values_json=@audit_json;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH IF XACT_STATE()<>0 ROLLBACK TRANSACTION; THROW; END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_create_working_schedule
    @actor_user_id bigint,
    @branch_public_id uniqueidentifier,
    @doctor_public_id uniqueidentifier,
    @room_public_id uniqueidentifier,
    @weekday_iso tinyint,
    @local_start_time time(0),
    @local_end_time time(0),
    @slot_duration_min smallint,
    @effective_from date,
    @effective_to date=NULL,
    @booking_horizon_days smallint=NULL,
    @breaks_json nvarchar(max)=NULL,
    @working_schedule_public_id uniqueidentifier OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @branch_id bigint=(SELECT branch_id FROM dbo.branches WHERE public_id=@branch_public_id AND is_active=1),
            @doctor_id bigint=(SELECT doctor_id FROM dbo.doctors WHERE public_id=@doctor_public_id),
            @room_id bigint=(SELECT room_id FROM dbo.rooms WHERE public_id=@room_public_id),
            @working_schedule_id bigint;
    IF @branch_id IS NULL OR @doctor_id IS NULL OR @room_id IS NULL
        THROW 53741,N'Chi nhánh, bác sĩ hoặc phòng không tồn tại.',1;
    EXEC dbo.sp_create_doctor_working_schedule @actor_user_id=@actor_user_id,@doctor_id=@doctor_id,
        @branch_id=@branch_id,@room_id=@room_id,@weekday_iso=@weekday_iso,
        @local_start_time=@local_start_time,@local_end_time=@local_end_time,
        @slot_duration_min=@slot_duration_min,@effective_from=@effective_from,@effective_to=@effective_to,
        @booking_horizon_days=@booking_horizon_days,@working_schedule_id=@working_schedule_id OUTPUT,
        @breaks_json=@breaks_json,@working_schedule_public_id=@working_schedule_public_id OUTPUT;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_update_working_schedule
    @actor_user_id bigint,
    @working_schedule_public_id uniqueidentifier,
    @expected_row_version binary(8),
    @doctor_public_id uniqueidentifier,
    @room_public_id uniqueidentifier,
    @weekday_iso tinyint,
    @local_start_time time(0),
    @local_end_time time(0),
    @slot_duration_min smallint,
    @effective_from date,
    @effective_to date=NULL,
    @booking_horizon_days smallint=NULL,
    @breaks_json nvarchar(max)=NULL
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    IF @weekday_iso NOT BETWEEN 1 AND 7 OR @local_start_time>=@local_end_time
       OR @slot_duration_min NOT BETWEEN 5 AND 480
       OR (@effective_to IS NOT NULL AND @effective_to<@effective_from)
       OR (@booking_horizon_days IS NOT NULL AND @booking_horizon_days NOT BETWEEN 1 AND 365)
        THROW 53700,N'Ca làm việc có ngày, giờ hoặc thời lượng không hợp lệ.',1;
    IF ISJSON(COALESCE(@breaks_json,N'[]'))<>1
        THROW 53701,N'Danh sách giờ nghỉ không hợp lệ.',1;
    IF EXISTS (SELECT 1 FROM OPENJSON(COALESCE(@breaks_json,N'[]')) WITH (
        localStartTime time(0) '$.localStartTime',localEndTime time(0) '$.localEndTime') b
        WHERE b.localStartTime IS NULL OR b.localEndTime IS NULL
           OR b.localStartTime>=b.localEndTime OR b.localStartTime<@local_start_time
           OR b.localEndTime>@local_end_time)
        THROW 53705,N'Giờ nghỉ phải nằm trọn trong ca làm việc.',1;
    IF EXISTS (SELECT 1 FROM OPENJSON(COALESCE(@breaks_json,N'[]')) a
        CROSS APPLY OPENJSON(a.value) WITH (localStartTime time(0) '$.localStartTime',localEndTime time(0) '$.localEndTime') av
        JOIN OPENJSON(COALESCE(@breaks_json,N'[]')) b ON TRY_CONVERT(int,a.[key])<TRY_CONVERT(int,b.[key])
        CROSS APPLY OPENJSON(b.value) WITH (localStartTime time(0) '$.localStartTime',localEndTime time(0) '$.localEndTime') bv
        WHERE av.localStartTime<bv.localEndTime AND av.localEndTime>bv.localStartTime)
        THROW 53706,N'Các khoảng nghỉ trong ca không được chồng nhau.',1;
    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @schedule_id bigint,@branch_id bigint,@doctor_id bigint,@room_id bigint;
        SELECT @schedule_id=working_schedule_id,@branch_id=branch_id
        FROM dbo.doctor_working_schedules WITH (UPDLOCK,HOLDLOCK)
        WHERE public_id=@working_schedule_public_id;
        IF @schedule_id IS NULL THROW 53742,N'Ca làm việc không tồn tại.',1;
        EXEC dbo.sp_assert_permission @actor_user_id,'SCHEDULES_MANAGE',@branch_id;
        IF NOT EXISTS (SELECT 1 FROM dbo.doctor_working_schedules
                       WHERE working_schedule_id=@schedule_id AND row_ver=@expected_row_version)
            THROW 53750,N'Ca làm việc đã thay đổi.',1;
        IF EXISTS (SELECT 1 FROM dbo.appointment_slots WHERE working_schedule_id=@schedule_id)
            THROW 52005,N'Ca đã sinh slot; không thể sửa.',1;
        SELECT @doctor_id=d.doctor_id FROM dbo.doctors d
        JOIN dbo.employees e ON e.employee_id=d.employee_id AND e.employment_status='ACTIVE'
        WHERE d.public_id=@doctor_public_id AND d.is_active=1
          AND EXISTS (SELECT 1 FROM dbo.doctor_branch_assignments a
              WHERE a.doctor_id=d.doctor_id AND a.branch_id=@branch_id AND a.is_active=1
                AND a.effective_from<=@effective_from
                AND (a.effective_to IS NULL OR a.effective_to>=COALESCE(@effective_to,@effective_from)));
        SELECT @room_id=room_id FROM dbo.rooms
        WHERE public_id=@room_public_id AND branch_id=@branch_id AND is_active=1;
        IF @doctor_id IS NULL OR @room_id IS NULL
            THROW 53741,N'Bác sĩ hoặc phòng không hợp lệ tại chi nhánh.',1;
        DELETE FROM dbo.doctor_schedule_breaks WHERE working_schedule_id=@schedule_id;
        UPDATE dbo.doctor_working_schedules SET doctor_id=@doctor_id,room_id=@room_id,
            weekday_iso=@weekday_iso,local_start_time=@local_start_time,local_end_time=@local_end_time,
            slot_duration_min=@slot_duration_min,effective_from=@effective_from,effective_to=@effective_to,
            booking_horizon_days=@booking_horizon_days,is_active=0,workflow_status='PROPOSED',
            decision_note=NULL,doctor_confirmed_at_utc=NULL,published_at_utc=NULL,updated_at_utc=SYSUTCDATETIME()
        WHERE working_schedule_id=@schedule_id;
        INSERT dbo.doctor_schedule_breaks(working_schedule_id,local_start_time,local_end_time,break_name)
        SELECT @schedule_id,b.localStartTime,b.localEndTime,NULLIF(TRIM(b.breakName),N'')
        FROM OPENJSON(COALESCE(@breaks_json,N'[]')) WITH (
            localStartTime time(0) '$.localStartTime',localEndTime time(0) '$.localEndTime',
            breakName nvarchar(100) '$.breakName') b;
        DECLARE @updated_entity varchar(36)=CONVERT(varchar(36),@working_schedule_public_id);
        EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'WORKING_SCHEDULE_UPDATED',
             'WORKING_SCHEDULE',@entity_id=@updated_entity;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH IF XACT_STATE()<>0 ROLLBACK TRANSACTION; THROW; END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_delete_working_schedule
    @actor_user_id bigint,
    @working_schedule_public_id uniqueidentifier,
    @expected_row_version binary(8)
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @schedule_id bigint,@branch_id bigint;
        SELECT @schedule_id=working_schedule_id,@branch_id=branch_id
        FROM dbo.doctor_working_schedules WITH (UPDLOCK,HOLDLOCK)
        WHERE public_id=@working_schedule_public_id;
        IF @schedule_id IS NULL THROW 53742,N'Ca làm việc không tồn tại.',1;
        EXEC dbo.sp_assert_permission @actor_user_id,'SCHEDULES_MANAGE',@branch_id;
        IF NOT EXISTS (SELECT 1 FROM dbo.doctor_working_schedules
                       WHERE working_schedule_id=@schedule_id AND row_ver=@expected_row_version)
            THROW 53750,N'Ca làm việc đã thay đổi.',1;
        IF EXISTS (SELECT 1 FROM dbo.appointment_slots WHERE working_schedule_id=@schedule_id)
            THROW 52005,N'Ca đã sinh slot; không thể xóa.',1;
        DELETE FROM dbo.doctor_schedule_breaks WHERE working_schedule_id=@schedule_id;
        DELETE FROM dbo.doctor_working_schedules WHERE working_schedule_id=@schedule_id;
        DECLARE @deleted_entity varchar(36)=CONVERT(varchar(36),@working_schedule_public_id);
        EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'WORKING_SCHEDULE_DELETED',
             'WORKING_SCHEDULE',@entity_id=@deleted_entity;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH IF XACT_STATE()<>0 ROLLBACK TRANSACTION; THROW; END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_list_my_working_schedules
    @actor_user_id bigint
AS
BEGIN
    SET NOCOUNT ON;
    EXEC dbo.sp_assert_actor @actor_user_id;
    IF NOT EXISTS (
        SELECT 1 FROM dbo.doctors d
        JOIN dbo.employees e ON e.employee_id=d.employee_id
        WHERE e.user_id=@actor_user_id AND e.employee_type='DOCTOR'
          AND e.is_active=1 AND e.employment_status='ACTIVE' AND d.is_active=1
    ) THROW 51002,N'Tài khoản không phải bác sĩ đang hoạt động.',1;

    SELECT CONVERT(varchar(36),w.public_id) AS publicId,
           CONVERT(varchar(36),b.public_id) AS branchPublicId,b.branch_name AS branchName,
           b.timezone_name AS timezoneName,r.room_name AS roomName,
           w.weekday_iso AS weekdayIso,CONVERT(char(5),w.local_start_time,108) AS localStartTime,
           CONVERT(char(5),w.local_end_time,108) AS localEndTime,w.slot_duration_min AS slotDurationMinutes,
           w.effective_from AS effectiveFrom,w.effective_to AS effectiveTo,
           w.workflow_status AS workflowStatus,w.decision_note AS decisionNote,
           JSON_QUERY(COALESCE((SELECT CONVERT(char(5),br.local_start_time,108) AS localStartTime,
               CONVERT(char(5),br.local_end_time,108) AS localEndTime,br.break_name AS breakName
               FROM dbo.doctor_schedule_breaks br WHERE br.working_schedule_id=w.working_schedule_id
               ORDER BY br.local_start_time FOR JSON PATH),N'[]')) AS breaksJson
    FROM dbo.doctor_working_schedules w
    JOIN dbo.doctors d ON d.doctor_id=w.doctor_id
    JOIN dbo.employees e ON e.employee_id=d.employee_id
    JOIN dbo.branches b ON b.branch_id=w.branch_id
    JOIN dbo.rooms r ON r.room_id=w.room_id
    WHERE e.user_id=@actor_user_id
    ORDER BY CASE w.workflow_status WHEN 'PROPOSED' THEN 0 WHEN 'DOCTOR_CONFIRMED' THEN 1
             WHEN 'PUBLISHED' THEN 2 ELSE 3 END,w.effective_from DESC,w.weekday_iso;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_decide_working_schedule
    @actor_user_id bigint,
    @working_schedule_public_id uniqueidentifier,
    @decision varchar(10),
    @reason nvarchar(500)=NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    EXEC dbo.sp_assert_actor @actor_user_id;
    IF @decision IS NULL OR @decision NOT IN ('CONFIRM','REJECT')
       OR (@decision='REJECT' AND LEN(LTRIM(RTRIM(COALESCE(@reason,N''))))<3)
        THROW 53751,N'Quyết định hoặc lý do từ chối không hợp lệ.',1;
    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @schedule_id bigint,@branch_id bigint,@doctor_user_id bigint,@status varchar(20);
        SELECT @schedule_id=w.working_schedule_id,@branch_id=w.branch_id,@status=w.workflow_status,
               @doctor_user_id=e.user_id
        FROM dbo.doctor_working_schedules w WITH (UPDLOCK,HOLDLOCK)
        JOIN dbo.doctors d ON d.doctor_id=w.doctor_id AND d.is_active=1
        JOIN dbo.employees e ON e.employee_id=d.employee_id AND e.is_active=1 AND e.employment_status='ACTIVE'
        WHERE w.public_id=@working_schedule_public_id;
        IF @schedule_id IS NULL THROW 53742,N'Ca làm việc không tồn tại.',1;
        IF @doctor_user_id IS NULL OR @doctor_user_id<>@actor_user_id
            THROW 51002,N'Bác sĩ chỉ được quyết định ca của chính mình.',1;
        IF @status<>'PROPOSED' THROW 53750,N'Ca làm việc đã được quyết định.',1;
        UPDATE dbo.doctor_working_schedules
        SET workflow_status=CASE WHEN @decision='CONFIRM' THEN 'DOCTOR_CONFIRMED' ELSE 'REJECTED' END,
            decision_note=CASE WHEN @decision='REJECT' THEN LTRIM(RTRIM(@reason)) ELSE NULL END,
            doctor_confirmed_at_utc=CASE WHEN @decision='CONFIRM' THEN SYSUTCDATETIME() ELSE NULL END,
            updated_at_utc=SYSUTCDATETIME()
        WHERE working_schedule_id=@schedule_id;
        DECLARE @decision_action varchar(100)=CASE WHEN @decision='CONFIRM'
            THEN 'WORKING_SCHEDULE_CONFIRMED' ELSE 'WORKING_SCHEDULE_REJECTED' END;
        DECLARE @decision_entity varchar(100)=CONVERT(varchar(36),@working_schedule_public_id);
        EXEC dbo.sp_write_audit @actor_user_id,@branch_id,@decision_action,'WORKING_SCHEDULE',@decision_entity;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_publish_working_schedule
    @actor_user_id bigint,
    @working_schedule_public_id uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @schedule_id bigint,@branch_id bigint,@doctor_id bigint,@room_id bigint,@weekday_iso tinyint,
            @start time(0),@end time(0),@effective_from date,@effective_to date,@status varchar(20);
    SELECT @schedule_id=working_schedule_id,@branch_id=branch_id,@doctor_id=doctor_id,@room_id=room_id,
           @weekday_iso=weekday_iso,@start=local_start_time,@end=local_end_time,
           @effective_from=effective_from,@effective_to=effective_to,@status=workflow_status
    FROM dbo.doctor_working_schedules WHERE public_id=@working_schedule_public_id;
    IF @schedule_id IS NULL THROW 53742,N'Ca làm việc không tồn tại.',1;
    EXEC dbo.sp_assert_permission @actor_user_id,'SCHEDULES_MANAGE',@branch_id;
    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @lock_result int,@resource nvarchar(255)=CONCAT(N'schedule-doctor:',@doctor_id,N':',@weekday_iso);
        EXEC @lock_result=sys.sp_getapplock @Resource=@resource,@LockMode='Exclusive',@LockOwner='Transaction',@LockTimeout=10000;
        IF @lock_result<0 THROW 53102,N'Không thể khóa lịch bác sĩ.',1;
        SET @resource=CONCAT(N'schedule-room:',@room_id,N':',@weekday_iso);
        EXEC @lock_result=sys.sp_getapplock @Resource=@resource,@LockMode='Exclusive',@LockOwner='Transaction',@LockTimeout=10000;
        IF @lock_result<0 THROW 53102,N'Không thể khóa lịch phòng.',1;
        SELECT @status=workflow_status FROM dbo.doctor_working_schedules WITH (UPDLOCK,HOLDLOCK)
        WHERE working_schedule_id=@schedule_id;
        IF @status<>'DOCTOR_CONFIRMED' THROW 53750,N'Bác sĩ chưa xác nhận hoặc ca đã công bố.',1;
        IF EXISTS (
            SELECT 1 FROM dbo.doctor_working_schedules w WITH (UPDLOCK,HOLDLOCK)
            WHERE w.working_schedule_id<>@schedule_id AND w.is_active=1 AND w.weekday_iso=@weekday_iso
              AND w.doctor_id=@doctor_id
              AND w.local_start_time<@end AND w.local_end_time>@start
              AND w.effective_from<=COALESCE(@effective_to,CONVERT(date,'99991231'))
              AND (w.effective_to IS NULL OR w.effective_to>=@effective_from)
        ) THROW 53704,N'Ca làm việc chồng lịch bác sĩ.',1;
        IF (SELECT COUNT(*) FROM dbo.doctor_working_schedules w WITH (UPDLOCK,HOLDLOCK)
            WHERE w.working_schedule_id<>@schedule_id AND w.is_active=1 AND w.weekday_iso=@weekday_iso
              AND w.room_id=@room_id AND w.local_start_time<@end AND w.local_end_time>@start
              AND w.effective_from<=COALESCE(@effective_to,CONVERT(date,'99991231'))
              AND (w.effective_to IS NULL OR w.effective_to>=@effective_from))
            >=(SELECT capacity FROM dbo.rooms WHERE room_id=@room_id)
            THROW 53704,N'Phòng đã đủ số bác sĩ theo sức chứa.',1;
        UPDATE dbo.doctor_working_schedules
        SET workflow_status='PUBLISHED',is_active=1,published_at_utc=SYSUTCDATETIME(),updated_at_utc=SYSUTCDATETIME()
        WHERE working_schedule_id=@schedule_id;
        DECLARE @published_entity varchar(100)=CONVERT(varchar(36),@working_schedule_public_id);
        EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'WORKING_SCHEDULE_PUBLISHED',
             'WORKING_SCHEDULE',@published_entity;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_generate_slots
    @actor_user_id bigint,
    @working_schedule_public_id uniqueidentifier,
    @from_date_local date,
    @to_date_local date,
    @created_count int OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @working_schedule_id bigint=(SELECT working_schedule_id FROM dbo.doctor_working_schedules
                                         WHERE public_id=@working_schedule_public_id);
    IF @working_schedule_id IS NULL THROW 53742,N'Ca làm việc không tồn tại.',1;
    EXEC dbo.sp_generate_doctor_slots @actor_user_id=@actor_user_id,
        @working_schedule_id=@working_schedule_id,@from_date_local=@from_date_local,
        @to_date_local=@to_date_local,@created_count=@created_count OUTPUT;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_request_time_off
    @actor_user_id bigint,
    @branch_public_id uniqueidentifier,
    @service_date_local date,
    @local_start_time time(0),
    @local_end_time time(0),
    @reason nvarchar(500),
    @time_off_public_id uniqueidentifier OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    EXEC dbo.sp_assert_actor @actor_user_id;
    DECLARE @branch_id bigint,@timezone_name sysname,@doctor_id bigint,@starts_utc datetime2(3),@ends_utc datetime2(3);
    SELECT @branch_id=branch_id,@timezone_name=timezone_name FROM dbo.branches
    WHERE public_id=@branch_public_id AND is_active=1;
    SELECT @doctor_id=d.doctor_id FROM dbo.doctors d
    JOIN dbo.employees e ON e.employee_id=d.employee_id
    WHERE e.user_id=@actor_user_id AND e.employee_type='DOCTOR' AND e.is_active=1
      AND e.employment_status='ACTIVE' AND d.is_active=1;
    IF @branch_id IS NULL OR @doctor_id IS NULL THROW 51002,N'Bác sĩ hoặc chi nhánh không hợp lệ.',1;
    IF @local_start_time IS NULL OR @local_end_time IS NULL OR @local_start_time>=@local_end_time
       OR LEN(LTRIM(RTRIM(COALESCE(@reason,N''))))<3
        THROW 53751,N'Khoảng giờ hoặc lý do nghỉ không hợp lệ.',1;
    IF NOT EXISTS (SELECT 1 FROM dbo.doctor_branch_assignments a WHERE a.doctor_id=@doctor_id
                   AND a.branch_id=@branch_id AND a.is_active=1 AND a.effective_from<=@service_date_local
                   AND (a.effective_to IS NULL OR a.effective_to>=@service_date_local))
        THROW 51002,N'Bác sĩ không làm việc tại chi nhánh vào ngày này.',1;
    DECLARE @local_start datetime2(0)=DATEADD(MINUTE,DATEDIFF(MINUTE,CONVERT(time(0),'00:00'),@local_start_time),
                                               CONVERT(datetime2(0),@service_date_local)),
            @local_end datetime2(0)=DATEADD(MINUTE,DATEDIFF(MINUTE,CONVERT(time(0),'00:00'),@local_end_time),
                                             CONVERT(datetime2(0),@service_date_local));
    SELECT @starts_utc=CONVERT(datetime2(3),@local_start AT TIME ZONE @timezone_name AT TIME ZONE 'UTC'),
           @ends_utc=CONVERT(datetime2(3),@local_end AT TIME ZONE @timezone_name AT TIME ZONE 'UTC');
    IF @starts_utc<=SYSUTCDATETIME() THROW 53752,N'Chỉ được báo bận cho thời gian tương lai.',1;
    BEGIN TRY
        BEGIN TRANSACTION;
        IF EXISTS (SELECT 1 FROM dbo.doctor_time_off WITH (UPDLOCK,HOLDLOCK)
                   WHERE doctor_id=@doctor_id AND (branch_id=@branch_id OR branch_id IS NULL)
                     AND status IN ('PENDING','APPROVED') AND starts_at_utc<@ends_utc AND ends_at_utc>@starts_utc)
            THROW 53753,N'Đã có yêu cầu nghỉ trùng thời gian.',1;
        INSERT dbo.doctor_time_off(doctor_id,branch_id,starts_at_utc,ends_at_utc,reason,requested_by_user_id)
        VALUES(@doctor_id,@branch_id,@starts_utc,@ends_utc,LTRIM(RTRIM(@reason)),@actor_user_id);
        SELECT @time_off_public_id=public_id FROM dbo.doctor_time_off WHERE doctor_time_off_id=SCOPE_IDENTITY();
        DECLARE @request_entity varchar(100)=CONVERT(varchar(36),@time_off_public_id);
        EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'DOCTOR_TIME_OFF_REQUESTED','DOCTOR_TIME_OFF',@request_entity;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_list_time_off
    @actor_user_id bigint,
    @branch_public_id uniqueidentifier=NULL
AS
BEGIN
    SET NOCOUNT ON;
    EXEC dbo.sp_assert_actor @actor_user_id;
    DECLARE @branch_id bigint=NULL,@doctor_id bigint=NULL;
    IF @branch_public_id IS NOT NULL
    BEGIN
        SELECT @branch_id=branch_id FROM dbo.branches WHERE public_id=@branch_public_id AND is_active=1;
        IF @branch_id IS NULL THROW 53740,N'Chi nhánh không tồn tại.',1;
        EXEC dbo.sp_assert_permission @actor_user_id,'SCHEDULES_MANAGE',@branch_id;
    END
    ELSE
    BEGIN
        SELECT @doctor_id=d.doctor_id FROM dbo.doctors d
        JOIN dbo.employees e ON e.employee_id=d.employee_id
        WHERE e.user_id=@actor_user_id AND e.employee_type='DOCTOR' AND e.is_active=1
          AND e.employment_status='ACTIVE' AND d.is_active=1;
        IF @doctor_id IS NULL THROW 51002,N'Tài khoản không phải bác sĩ đang hoạt động.',1;
    END;
    SELECT CONVERT(varchar(36),t.public_id) AS publicId,CONVERT(varchar(36),b.public_id) AS branchPublicId,
           b.branch_name AS branchName,e.full_name AS doctorName,
           CONVERT(char(10),t.starts_at_utc AT TIME ZONE 'UTC' AT TIME ZONE b.timezone_name,23) AS serviceDate,
           CONVERT(char(5),t.starts_at_utc AT TIME ZONE 'UTC' AT TIME ZONE b.timezone_name,108) AS localStartTime,
           CONVERT(char(5),t.ends_at_utc AT TIME ZONE 'UTC' AT TIME ZONE b.timezone_name,108) AS localEndTime,
           t.reason,t.decision_note AS decisionNote,t.status,
           (SELECT COUNT(*) FROM dbo.appointments a WHERE a.doctor_id=t.doctor_id AND a.branch_id=t.branch_id
              AND a.occupies_slot=1 AND a.scheduled_start_utc<t.ends_at_utc
              AND a.scheduled_end_utc>t.starts_at_utc) AS appointmentConflictCount
    FROM dbo.doctor_time_off t
    JOIN dbo.doctors d ON d.doctor_id=t.doctor_id
    JOIN dbo.employees e ON e.employee_id=d.employee_id
    JOIN dbo.branches b ON b.branch_id=t.branch_id
    WHERE (@branch_id IS NOT NULL AND t.branch_id=@branch_id)
       OR (@doctor_id IS NOT NULL AND t.doctor_id=@doctor_id)
    ORDER BY CASE t.status WHEN 'PENDING' THEN 0 ELSE 1 END,t.starts_at_utc DESC;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_decide_time_off
    @actor_user_id bigint,
    @time_off_public_id uniqueidentifier,
    @decision varchar(10),
    @decision_note nvarchar(500)=NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    EXEC dbo.sp_assert_actor @actor_user_id;
    IF @decision IS NULL OR @decision NOT IN ('APPROVE','REJECT','CANCEL')
       OR (@decision='REJECT' AND LEN(LTRIM(RTRIM(COALESCE(@decision_note,N''))))<3)
        THROW 53751,N'Quyết định hoặc lý do từ chối không hợp lệ.',1;
    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @time_off_id bigint,@branch_id bigint,@requester_id bigint,@status varchar(20);
        SELECT @time_off_id=doctor_time_off_id,@branch_id=branch_id,
               @requester_id=requested_by_user_id,@status=status
        FROM dbo.doctor_time_off WITH (UPDLOCK,HOLDLOCK) WHERE public_id=@time_off_public_id;
        IF @time_off_id IS NULL THROW 53742,N'Yêu cầu nghỉ không tồn tại.',1;
        IF @status<>'PENDING' THROW 53750,N'Yêu cầu nghỉ đã được xử lý.',1;
        IF @decision='CANCEL'
        BEGIN
            IF @requester_id<>@actor_user_id THROW 51002,N'Chỉ bác sĩ đã yêu cầu được hủy.',1;
        END
        ELSE EXEC dbo.sp_assert_permission @actor_user_id,'SCHEDULES_MANAGE',@branch_id;
        IF @decision='APPROVE'
        BEGIN
            -- Lock each open slot before the approval trigger checks appointments.
            -- Booking takes an update lock on the same slot, so a concurrent booking
            -- either finishes first and is reported as a conflict, or sees BLOCKED.
            UPDATE s SET status='BLOCKED',blocked_reason=N'Bác sĩ nghỉ đã được duyệt',
                         updated_at_utc=SYSUTCDATETIME()
            FROM dbo.appointment_slots s
            JOIN dbo.doctor_time_off t ON t.doctor_time_off_id=@time_off_id
              AND s.doctor_id=t.doctor_id AND s.branch_id=t.branch_id
              AND s.starts_at_utc<t.ends_at_utc AND s.ends_at_utc>t.starts_at_utc
            WHERE s.status='OPEN' AND s.walk_in_encounter_id IS NULL;
        END;
        UPDATE dbo.doctor_time_off
        SET status=CASE @decision WHEN 'APPROVE' THEN 'APPROVED' WHEN 'REJECT' THEN 'REJECTED' ELSE 'CANCELLED' END,
            decision_note=CASE WHEN @decision='REJECT' THEN LTRIM(RTRIM(@decision_note)) ELSE NULL END,
            approved_by_user_id=CASE WHEN @decision='APPROVE' THEN @actor_user_id ELSE NULL END,
            approved_at_utc=CASE WHEN @decision='APPROVE' THEN SYSUTCDATETIME() ELSE NULL END
        WHERE doctor_time_off_id=@time_off_id;
        DECLARE @time_off_action varchar(100)=CASE @decision WHEN 'APPROVE' THEN 'DOCTOR_TIME_OFF_APPROVED'
            WHEN 'REJECT' THEN 'DOCTOR_TIME_OFF_REJECTED' ELSE 'DOCTOR_TIME_OFF_CANCELLED' END;
        DECLARE @time_off_entity varchar(100)=CONVERT(varchar(36),@time_off_public_id);
        EXEC dbo.sp_write_audit @actor_user_id,@branch_id,@time_off_action,'DOCTOR_TIME_OFF',@time_off_entity;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_generate_doctor_slots_system
    @working_schedule_public_id uniqueidentifier,
    @from_date_local date,
    @to_date_local date,
    @created_count int OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    IF IS_MEMBER(N'clinic_job_executor')<>1 AND IS_SRVROLEMEMBER(N'sysadmin')<>1
        THROW 53710,N'Chỉ Scheduler Worker được tự động sinh slot.',1;
    DECLARE @working_schedule_id bigint=(SELECT working_schedule_id FROM dbo.doctor_working_schedules
                                         WHERE public_id=@working_schedule_public_id);
    IF @working_schedule_id IS NULL THROW 53742,N'Ca làm việc không tồn tại.',1;
    EXEC dbo.sp_generate_doctor_slots @actor_user_id=NULL,@working_schedule_id=@working_schedule_id,
        @from_date_local=@from_date_local,@to_date_local=@to_date_local,@created_count=@created_count OUTPUT;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_generate_all_doctor_slots_system
    @created_count int OUTPUT,
    @request_id uniqueidentifier = NULL
AS
BEGIN
    SET NOCOUNT ON;
    IF IS_MEMBER(N'clinic_job_executor')<>1 AND IS_SRVROLEMEMBER(N'sysadmin')<>1
        THROW 53710,N'Chỉ Scheduler Worker được tự động sinh slot.',1;
    BEGIN TRY
        IF @request_id IS NOT NULL
            EXEC sys.sp_set_session_context @key=N'request_id',@value=@request_id;
        SET @created_count=0;
        DECLARE @schedule_id bigint,@branch_id bigint,@horizon smallint,@from_date date,@to_date date,@schedule_count int;
        DECLARE schedule_cursor CURSOR LOCAL FAST_FORWARD FOR
            SELECT w.working_schedule_id,w.branch_id,COALESCE(w.booking_horizon_days,b.booking_horizon_days)
            FROM dbo.doctor_working_schedules w JOIN dbo.branches b ON b.branch_id=w.branch_id
            WHERE w.is_active=1 AND w.workflow_status='PUBLISHED' AND b.is_active=1;
        OPEN schedule_cursor;
        FETCH NEXT FROM schedule_cursor INTO @schedule_id,@branch_id,@horizon;
        WHILE @@FETCH_STATUS=0
        BEGIN
            EXEC dbo.sp_get_branch_business_date @branch_id,NULL,@from_date OUTPUT;
            SET @to_date=DATEADD(DAY,@horizon,@from_date);
            SET @schedule_count=0;
            EXEC dbo.sp_generate_doctor_slots @actor_user_id=NULL,@working_schedule_id=@schedule_id,
                @from_date_local=@from_date,@to_date_local=@to_date,@created_count=@schedule_count OUTPUT;
            SET @created_count+=@schedule_count;
            FETCH NEXT FROM schedule_cursor INTO @schedule_id,@branch_id,@horizon;
        END;
        CLOSE schedule_cursor;
        DEALLOCATE schedule_cursor;
        IF @request_id IS NOT NULL
            EXEC sys.sp_set_session_context @key=N'request_id',@value=NULL;
    END TRY
    BEGIN CATCH
        IF CURSOR_STATUS('local','schedule_cursor')>=0 CLOSE schedule_cursor;
        IF CURSOR_STATUS('local','schedule_cursor')>-3 DEALLOCATE schedule_cursor;
        IF @request_id IS NOT NULL
            EXEC sys.sp_set_session_context @key=N'request_id',@value=NULL;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_book_appointment
    @actor_user_id bigint,
    @patient_public_id uniqueidentifier,
    @slot_public_id uniqueidentifier,
    @service_public_id uniqueidentifier,
    @booking_channel varchar(20),
    @chief_complaint nvarchar(1000)=NULL,
    @patient_note nvarchar(1000)=NULL,
    @idempotency_key uniqueidentifier,
    @appointment_public_id uniqueidentifier OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @patient_id bigint=(SELECT patient_id FROM dbo.patients WHERE public_id=@patient_public_id),
            @slot_id bigint=(SELECT slot_id FROM dbo.appointment_slots WHERE public_id=@slot_public_id),
            @service_id bigint=(SELECT service_id FROM dbo.services WHERE public_id=@service_public_id),
            @appointment_id bigint;
    IF @patient_id IS NULL OR @slot_id IS NULL OR @service_id IS NULL
        THROW 53743,N'Hồ sơ, slot hoặc dịch vụ không tồn tại.',1;
    EXEC dbo.sp_book_appointment @actor_user_id=@actor_user_id,@patient_id=@patient_id,@slot_id=@slot_id,
        @service_id=@service_id,@booking_channel=@booking_channel,@chief_complaint=@chief_complaint,
        @patient_note=@patient_note,@idempotency_key=@idempotency_key,@appointment_id=@appointment_id OUTPUT;
    SELECT @appointment_public_id=public_id FROM dbo.appointments WHERE appointment_id=@appointment_id;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_reschedule_appointment
    @actor_user_id bigint,
    @appointment_public_id uniqueidentifier,
    @new_slot_public_id uniqueidentifier,
    @new_service_public_id uniqueidentifier=NULL,
    @reason nvarchar(500),
    @idempotency_key uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @appointment_id bigint=(SELECT appointment_id FROM dbo.appointments WHERE public_id=@appointment_public_id),
            @new_slot_id bigint=(SELECT slot_id FROM dbo.appointment_slots WHERE public_id=@new_slot_public_id),
            @new_service_id bigint=(SELECT service_id FROM dbo.services WHERE public_id=@new_service_public_id);
    IF @appointment_id IS NULL OR @new_slot_id IS NULL OR (@new_service_public_id IS NOT NULL AND @new_service_id IS NULL)
        THROW 53744,N'Lịch hẹn, slot hoặc dịch vụ mới không tồn tại.',1;
    EXEC dbo.sp_reschedule_appointment @actor_user_id=@actor_user_id,@appointment_id=@appointment_id,
        @new_slot_id=@new_slot_id,@new_service_id=@new_service_id,@reason=@reason,
        @idempotency_key=@idempotency_key;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_confirm_appointment
    @actor_user_id bigint,@appointment_public_id uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @appointment_id bigint=(SELECT appointment_id FROM dbo.appointments WHERE public_id=@appointment_public_id);
    IF @appointment_id IS NULL THROW 53745,N'Lịch hẹn không tồn tại.',1;
    EXEC dbo.sp_confirm_appointment @actor_user_id=@actor_user_id,@appointment_id=@appointment_id;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_cancel_appointment
    @actor_user_id bigint,@appointment_public_id uniqueidentifier,@reason nvarchar(500)
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @appointment_id bigint=(SELECT appointment_id FROM dbo.appointments WHERE public_id=@appointment_public_id);
    IF @appointment_id IS NULL THROW 53745,N'Lịch hẹn không tồn tại.',1;
    EXEC dbo.sp_cancel_appointment @actor_user_id=@actor_user_id,@appointment_id=@appointment_id,@reason=@reason;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_mark_appointment_no_show
    @actor_user_id bigint,@appointment_public_id uniqueidentifier,@reason nvarchar(500)=NULL
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @appointment_id bigint=(SELECT appointment_id FROM dbo.appointments WHERE public_id=@appointment_public_id);
    IF @appointment_id IS NULL THROW 53745,N'Lịch hẹn không tồn tại.',1;
    EXEC dbo.sp_mark_appointment_no_show @actor_user_id=@actor_user_id,@appointment_id=@appointment_id,@reason=@reason;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_list_my_appointments
    @actor_user_id bigint
AS
BEGIN
    SET NOCOUNT ON;
    EXEC dbo.sp_assert_permission @actor_user_id,'APPOINTMENTS_SELF',NULL;
    SELECT CONVERT(varchar(36),a.public_id) AS publicId,a.appointment_code AS code,a.status,
        a.booking_channel AS bookingChannel,a.scheduled_start_utc AS scheduledStartUtc,
        a.scheduled_end_utc AS scheduledEndUtc,a.hold_expires_at_utc AS holdExpiresAtUtc,
        a.chief_complaint AS chiefComplaint,a.patient_note AS patientNote,a.cancellation_reason AS cancellationReason,
        sl.service_date_local AS serviceDateLocal,CONVERT(char(5),sl.start_time_local,108) AS startTimeLocal,
        CONVERT(char(5),sl.end_time_local,108) AS endTimeLocal,CONVERT(varchar(36),sl.public_id) AS slotPublicId,
        CONVERT(varchar(36),b.public_id) AS branchPublicId,b.branch_name AS branchName,b.timezone_name AS timezoneName,
        CONVERT(varchar(36),p.public_id) AS patientPublicId,p.patient_code AS patientCode,p.full_name AS patientName,
        CONVERT(varchar(36),d.public_id) AS doctorPublicId,e.full_name AS doctorName,
        CONVERT(varchar(36),svc.public_id) AS servicePublicId,svc.service_code AS serviceCode,svc.service_name AS serviceName,
        r.room_name AS roomName,a.row_ver AS rowVersion
    FROM dbo.appointments a
    JOIN dbo.v_patient_identity_members identity_member ON identity_member.patient_id=a.patient_id
    JOIN dbo.user_patient_access ua ON ua.patient_id=identity_member.canonical_patient_id AND ua.user_id=@actor_user_id
        AND ua.status='ACTIVE' AND ua.is_booking_allowed=1 AND ua.revoked_at_utc IS NULL
    JOIN dbo.appointment_slots sl ON sl.slot_id=a.slot_id JOIN dbo.branches b ON b.branch_id=a.branch_id
    JOIN dbo.patients p ON p.patient_id=identity_member.canonical_patient_id JOIN dbo.doctors d ON d.doctor_id=a.doctor_id
    JOIN dbo.employees e ON e.employee_id=d.employee_id JOIN dbo.services svc ON svc.service_id=a.service_id
    JOIN dbo.rooms r ON r.room_id=sl.room_id
    ORDER BY a.scheduled_start_utc DESC;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_list_admin_available_slots
    @actor_user_id bigint,@branch_public_id uniqueidentifier,@service_public_id uniqueidentifier,
    @service_date_local date
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @branch_id bigint=(SELECT branch_id FROM dbo.branches WHERE public_id=@branch_public_id),
            @service_id bigint=(SELECT service_id FROM dbo.services WHERE public_id=@service_public_id);
    IF @branch_id IS NULL OR @service_id IS NULL THROW 53740,N'Chi nhánh hoặc dịch vụ không tồn tại.',1;
    EXEC dbo.sp_assert_permission @actor_user_id,'APPOINTMENTS_MANAGE',@branch_id;
    SELECT s.public_id AS slot_public_id,b.public_id AS branch_public_id,b.branch_code,b.branch_name,b.timezone_name,
           d.public_id AS doctor_public_id,e.full_name AS doctor_name,r.public_id AS room_public_id,
           r.room_code,r.room_name,svc.public_id AS service_public_id,svc.service_code,svc.service_name,
           CONVERT(varchar(30),bp.price_amount) AS price_amount,bp.currency_code,s.service_date_local,
           s.start_time_local,s.end_time_local,s.starts_at_utc,s.ends_at_utc
    FROM dbo.appointment_slots s
    JOIN dbo.branches b ON b.branch_id=s.branch_id AND b.is_active=1
    JOIN dbo.doctors d ON d.doctor_id=s.doctor_id AND d.is_active=1
    JOIN dbo.employees e ON e.employee_id=d.employee_id AND e.is_active=1 AND e.employment_status='ACTIVE'
    JOIN dbo.doctor_branch_assignments dba ON dba.doctor_id=d.doctor_id AND dba.branch_id=s.branch_id
      AND dba.is_active=1 AND dba.effective_from<=s.service_date_local
      AND (dba.effective_to IS NULL OR dba.effective_to>=s.service_date_local)
    JOIN dbo.rooms r ON r.room_id=s.room_id AND r.is_active=1
    JOIN dbo.doctor_services ds ON ds.doctor_id=d.doctor_id AND ds.service_id=@service_id AND ds.is_active=1
    JOIN dbo.services svc ON svc.service_id=ds.service_id AND svc.is_active=1
    JOIN dbo.service_branch_prices bp ON bp.branch_id=s.branch_id AND bp.service_id=svc.service_id
      AND bp.is_available=1 AND bp.effective_from<=s.service_date_local
      AND (bp.effective_to IS NULL OR bp.effective_to>=s.service_date_local)
    WHERE s.branch_id=@branch_id AND s.service_date_local=@service_date_local AND s.status='OPEN'
      AND (svc.service_type NOT IN ('CONSULTATION','LAB','IMAGING','PROCEDURE','VACCINATION')
           OR r.room_type = CASE WHEN svc.service_type='VACCINATION' THEN 'PROCEDURE' ELSE svc.service_type END)
      AND s.starts_at_utc>SYSUTCDATETIME()
      AND s.walk_in_encounter_id IS NULL
      AND COALESCE(ds.custom_duration_min,svc.default_duration_min)<=DATEDIFF(MINUTE,s.starts_at_utc,s.ends_at_utc)
      AND NOT EXISTS (SELECT 1 FROM dbo.appointments a WHERE a.slot_id=s.slot_id AND a.occupies_slot=1)
    ORDER BY s.start_time_local,e.full_name;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_list_admin_appointments
    @actor_user_id bigint,
    @branch_public_id uniqueidentifier,
    @service_date_local date,
    @status varchar(20)=NULL,
    @query nvarchar(100)=NULL
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @branch_id bigint=(SELECT branch_id FROM dbo.branches WHERE public_id=@branch_public_id),
            @doctor_only bit = 0, @doctor_id bigint;
    IF @branch_id IS NULL THROW 53740,N'Chi nhánh không tồn tại.',1;
    EXEC dbo.sp_assert_permission @actor_user_id,'APPOINTMENTS_MANAGE',@branch_id;
    IF EXISTS (SELECT 1 FROM dbo.user_roles ur JOIN dbo.roles role ON role.role_id = ur.role_id
               WHERE ur.user_id = @actor_user_id AND role.role_code = 'DOCTOR' AND ur.is_active = 1
                 AND ur.valid_from_utc <= SYSUTCDATETIME()
                 AND (ur.valid_to_utc IS NULL OR ur.valid_to_utc > SYSUTCDATETIME())
                 AND (ur.branch_id IS NULL OR ur.branch_id = @branch_id))
       AND NOT EXISTS (SELECT 1 FROM dbo.user_roles ur JOIN dbo.roles role ON role.role_id = ur.role_id
                       WHERE ur.user_id = @actor_user_id AND role.role_code IN ('ADMIN','MANAGER','RECEPTIONIST')
                         AND ur.is_active = 1 AND ur.valid_from_utc <= SYSUTCDATETIME()
                         AND (ur.valid_to_utc IS NULL OR ur.valid_to_utc > SYSUTCDATETIME())
                         AND (ur.branch_id IS NULL OR ur.branch_id = @branch_id))
    BEGIN
        SET @doctor_only = 1;
        SELECT @doctor_id = d.doctor_id FROM dbo.doctors d
        JOIN dbo.employees emp ON emp.employee_id = d.employee_id WHERE emp.user_id = @actor_user_id;
    END;
    SELECT TOP(200) CONVERT(varchar(36),a.public_id) AS publicId,a.appointment_code AS code,a.status,
        a.booking_channel AS bookingChannel,a.scheduled_start_utc AS scheduledStartUtc,
        a.scheduled_end_utc AS scheduledEndUtc,a.hold_expires_at_utc AS holdExpiresAtUtc,
        a.chief_complaint AS chiefComplaint,a.patient_note AS patientNote,a.cancellation_reason AS cancellationReason,
        sl.service_date_local AS serviceDateLocal,CONVERT(char(5),sl.start_time_local,108) AS startTimeLocal,
        CONVERT(char(5),sl.end_time_local,108) AS endTimeLocal,CONVERT(varchar(36),sl.public_id) AS slotPublicId,
        CONVERT(varchar(36),b.public_id) AS branchPublicId,b.branch_name AS branchName,b.timezone_name AS timezoneName,
        CONVERT(varchar(36),p.public_id) AS patientPublicId,p.patient_code AS patientCode,p.full_name AS patientName,
        CONVERT(varchar(36),d.public_id) AS doctorPublicId,e.full_name AS doctorName,
        CONVERT(varchar(36),svc.public_id) AS servicePublicId,svc.service_code AS serviceCode,svc.service_name AS serviceName,
        r.room_name AS roomName,a.row_ver AS rowVersion
    FROM dbo.appointments a JOIN dbo.appointment_slots sl ON sl.slot_id=a.slot_id
    JOIN dbo.branches b ON b.branch_id=a.branch_id JOIN dbo.patients p ON p.patient_id=a.patient_id
    JOIN dbo.doctors d ON d.doctor_id=a.doctor_id JOIN dbo.employees e ON e.employee_id=d.employee_id
    JOIN dbo.services svc ON svc.service_id=a.service_id JOIN dbo.rooms r ON r.room_id=sl.room_id
    WHERE a.branch_id=@branch_id AND sl.service_date_local=@service_date_local
      AND (@doctor_only = 0 OR a.doctor_id = @doctor_id)
      AND (@status IS NULL OR a.status=@status)
      AND (@query IS NULL OR a.appointment_code LIKE '%'+CONVERT(varchar(100),@query)+'%'
           OR p.patient_code LIKE '%'+CONVERT(varchar(100),@query)+'%' OR p.full_name LIKE N'%'+@query+N'%')
    ORDER BY a.scheduled_start_utc,a.appointment_id;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_get_appointment
    @actor_user_id bigint,@appointment_public_id uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @appointment_id bigint=(SELECT appointment_id FROM dbo.appointments WHERE public_id=@appointment_public_id);
    IF @appointment_id IS NULL THROW 53745,N'Lịch hẹn không tồn tại.',1;
    EXEC dbo.sp_assert_appointment_access @actor_user_id,@appointment_id,1;
    SELECT CONVERT(varchar(36),a.public_id) AS publicId,a.appointment_code AS code,a.status,
        a.booking_channel AS bookingChannel,a.scheduled_start_utc AS scheduledStartUtc,
        a.scheduled_end_utc AS scheduledEndUtc,a.hold_expires_at_utc AS holdExpiresAtUtc,
        a.chief_complaint AS chiefComplaint,a.patient_note AS patientNote,a.cancellation_reason AS cancellationReason,
        sl.service_date_local AS serviceDateLocal,CONVERT(char(5),sl.start_time_local,108) AS startTimeLocal,
        CONVERT(char(5),sl.end_time_local,108) AS endTimeLocal,CONVERT(varchar(36),sl.public_id) AS slotPublicId,
        CONVERT(varchar(36),b.public_id) AS branchPublicId,b.branch_name AS branchName,b.timezone_name AS timezoneName,
        CONVERT(varchar(36),p.public_id) AS patientPublicId,p.patient_code AS patientCode,p.full_name AS patientName,
        CONVERT(varchar(36),d.public_id) AS doctorPublicId,e.full_name AS doctorName,
        CONVERT(varchar(36),svc.public_id) AS servicePublicId,svc.service_code AS serviceCode,svc.service_name AS serviceName,
        r.room_name AS roomName,a.row_ver AS rowVersion
    FROM dbo.appointments a JOIN dbo.appointment_slots sl ON sl.slot_id=a.slot_id
    JOIN dbo.branches b ON b.branch_id=a.branch_id JOIN dbo.patients p ON p.patient_id=a.patient_id
    JOIN dbo.doctors d ON d.doctor_id=a.doctor_id JOIN dbo.employees e ON e.employee_id=d.employee_id
    JOIN dbo.services svc ON svc.service_id=a.service_id JOIN dbo.rooms r ON r.room_id=sl.room_id
    WHERE a.appointment_id=@appointment_id;
END;
GO

/*=============================================================================
  16. COMMAND PROCEDURES - CHECK-IN, WALK-IN, HÀNG ĐỢI VÀ LƯỢT KHÁM
=============================================================================*/

CREATE OR ALTER PROCEDURE dbo.sp_allocate_queue_ticket_internal
    @actor_user_id bigint,
    @encounter_id bigint,
    @queue_type varchar(20) = 'GENERAL',
    @priority_level tinyint = 0,
    @queue_ticket_id bigint OUTPUT,
    @display_number varchar(20) OUTPUT,
    @arrival_id bigint = NULL
AS
BEGIN
    SET NOCOUNT ON;
    IF @@TRANCOUNT = 0
        THROW 53200, N'Bộ cấp số hàng đợi phải chạy trong transaction nghiệp vụ.', 1;
    IF @queue_type NOT IN ('GENERAL','PRIORITY','LAB','PHARMACY') OR @priority_level NOT BETWEEN 0 AND 9
        THROW 53201, N'Loại hoặc mức ưu tiên hàng đợi không hợp lệ.', 1;

    DECLARE @branch_id bigint, @status varchar(20), @arrived_at_utc datetime2(3), @business_date date;
    SELECT @branch_id = branch_id, @status = status, @arrived_at_utc = arrived_at_utc
    FROM dbo.encounters WITH (UPDLOCK,HOLDLOCK) WHERE encounter_id = @encounter_id;
    IF @status <> 'WAITING' THROW 53202, N'Chỉ cấp số cho lượt khám đang WAITING.', 1;
    IF EXISTS (SELECT 1 FROM dbo.queue_tickets WHERE encounter_id = @encounter_id)
        THROW 53203, N'Lượt khám đã có số hàng đợi.', 1;
    EXEC dbo.sp_get_branch_business_date @branch_id, @arrived_at_utc, @business_date OUTPUT;

    DECLARE @lock_result int;
    DECLARE @resource nvarchar(255) = CONCAT(N'queue:', @branch_id, N':', CONVERT(char(8),@business_date,112), N':', @queue_type);
    EXEC @lock_result = sys.sp_getapplock
        @Resource=@resource, @LockMode='Exclusive', @LockOwner='Transaction', @LockTimeout=10000;
    IF @lock_result < 0 THROW 53204, N'Không thể khóa bộ cấp số hàng đợi.', 1;

    DECLARE @session_id bigint, @prefix varchar(10) = CASE WHEN @queue_type='PRIORITY' THEN 'P' ELSE 'A' END;
    SELECT @session_id = queue_session_id, @prefix = prefix
    FROM dbo.queue_sessions WITH (UPDLOCK,HOLDLOCK)
    WHERE branch_id = @branch_id AND queue_date_local = @business_date AND queue_type = @queue_type;
    IF @session_id IS NULL
    BEGIN
        INSERT dbo.queue_sessions
            (branch_id, queue_date_local, queue_type, prefix, last_number, status)
        VALUES (@branch_id, @business_date, @queue_type, @prefix, 0, 'OPEN');
        SET @session_id = SCOPE_IDENTITY();
    END;

    IF EXISTS (SELECT 1 FROM dbo.queue_sessions WHERE queue_session_id=@session_id AND status='CLOSED')
    BEGIN
        IF @queue_type<>'GENERAL' THROW 53205,N'Phiên hàng đợi đã đóng.',1;
        UPDATE dbo.queue_sessions SET status='OPEN',closed_at_utc=NULL WHERE queue_session_id=@session_id;
        DECLARE @reopened_public_id uniqueidentifier=(SELECT public_id FROM dbo.queue_sessions WHERE queue_session_id=@session_id);
        DECLARE @reopened_entity_id varchar(100)=CONVERT(varchar(36),@reopened_public_id);
        EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'QUEUE_SESSION_AUTO_REOPENED',
             'QUEUE_SESSION',@reopened_entity_id,NULL,N'{"source":"NEW_ARRIVAL"}';
        INSERT dbo.outbox_events(aggregate_type,aggregate_id,event_type,payload_json)
        VALUES('QUEUE_SESSION',@reopened_entity_id,'QUEUE_SESSION_AUTO_REOPENED',
            CONCAT(N'{"queueSessionPublicId":"',@reopened_entity_id,N'","status":"OPEN"}'));
    END;

    DECLARE @queue_number int;
    IF @arrival_id IS NOT NULL
    BEGIN
        SELECT @queue_number=queue_number,@display_number=display_number
        FROM dbo.reception_arrivals WITH (UPDLOCK,HOLDLOCK)
        WHERE arrival_id=@arrival_id AND queue_session_id=@session_id AND status='CALLED'
          AND encounter_id IS NULL;
        IF @queue_number IS NULL THROW 53812,N'Số tiếp đón không còn hợp lệ.',1;
        IF EXISTS (SELECT 1 FROM dbo.queue_tickets WHERE queue_session_id=@session_id AND queue_number=@queue_number)
            THROW 53812,N'Số tiếp đón đã được chuyển sang hàng chờ khám.',1;
    END
    ELSE
    BEGIN
        DECLARE @number_output TABLE (queue_number int);
        UPDATE dbo.queue_sessions WITH (UPDLOCK,HOLDLOCK)
           SET last_number = last_number + 1
           OUTPUT inserted.last_number INTO @number_output(queue_number)
         WHERE queue_session_id = @session_id;
        SET @queue_number = (SELECT queue_number FROM @number_output);
        SET @display_number = CONCAT(@prefix, RIGHT('0000' + CONVERT(varchar(10), @queue_number), 4));
    END;

    INSERT dbo.queue_tickets
        (queue_session_id, encounter_id, queue_number, display_number,
         priority_level, status, called_by_user_id)
    VALUES
        (@session_id, @encounter_id, @queue_number, @display_number,
         @priority_level, 'WAITING', NULL);
    SET @queue_ticket_id = SCOPE_IDENTITY();
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_check_in_appointment
    @actor_user_id bigint,
    @appointment_id bigint,
    @priority_level tinyint = 0,
    @idempotency_key uniqueidentifier,
    @encounter_id bigint OUTPUT,
    @queue_ticket_id bigint OUTPUT,
    @display_number varchar(20) OUTPUT,
    @arrival_id bigint = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF @priority_level NOT BETWEEN 0 AND 9
        THROW 53201,N'Mức ưu tiên hàng đợi phải từ 0 đến 9.',1;
    DECLARE @branch_id bigint;
    SELECT @branch_id = branch_id FROM dbo.appointments WHERE appointment_id = @appointment_id;
    IF @branch_id IS NULL THROW 53208,N'Lịch hẹn không tồn tại.',1;
    EXEC dbo.sp_assert_permission @actor_user_id, 'ENCOUNTERS_CREATE', @branch_id;
    DECLARE @request_hash binary(32) = HASHBYTES('SHA2_256', CONCAT(@appointment_id,'|',@priority_level));

    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @old_hash binary(32), @old_state varchar(20), @old_resource bigint;
        SELECT @old_hash=request_hash, @old_state=status, @old_resource=resource_id
        FROM dbo.idempotency_requests WITH (UPDLOCK,HOLDLOCK)
        WHERE actor_user_id=@actor_user_id AND operation_code='CHECK_IN_APPOINTMENT'
          AND idempotency_key=@idempotency_key;
        IF @old_hash IS NOT NULL
        BEGIN
            IF @old_hash<>@request_hash THROW 53206, N'Idempotency key đã dùng với payload khác.', 1;
            IF @old_state='COMPLETED'
            BEGIN
                SET @encounter_id=@old_resource;
                SELECT @queue_ticket_id=queue_ticket_id,@display_number=display_number
                FROM dbo.queue_tickets WHERE encounter_id=@encounter_id;
                COMMIT TRANSACTION; RETURN;
            END;
            THROW 53207, N'Yêu cầu check-in đang được xử lý.', 1;
        END;
        INSERT dbo.idempotency_requests
            (actor_user_id,operation_code,idempotency_key,request_hash,status,expires_at_utc)
        VALUES (@actor_user_id,'CHECK_IN_APPOINTMENT',@idempotency_key,@request_hash,'PROCESSING',DATEADD(DAY,1,SYSUTCDATETIME()));

        DECLARE @status varchar(20), @patient_id bigint, @doctor_id bigint, @room_id bigint,
                @service_id bigint, @start_utc datetime2(3), @end_utc datetime2(3),
                @service_date date, @complaint nvarchar(1000), @appointment_public_id uniqueidentifier,
                @early_minutes smallint, @late_minutes smallint, @unit_price decimal(19,2);
        SELECT @status=a.status,@patient_id=a.patient_id,@doctor_id=a.doctor_id,
               @room_id=s.room_id,@service_id=a.service_id,@start_utc=a.scheduled_start_utc,
               @end_utc=a.scheduled_end_utc,@service_date=s.service_date_local,@complaint=a.chief_complaint,
               @appointment_public_id=a.public_id,@early_minutes=b.check_in_early_minutes,
               @late_minutes=b.check_in_late_minutes
        FROM dbo.appointments a WITH (UPDLOCK,HOLDLOCK)
        JOIN dbo.appointment_slots s ON s.slot_id=a.slot_id
        JOIN dbo.branches b ON b.branch_id=a.branch_id AND b.is_active=1
        WHERE a.appointment_id=@appointment_id;
        IF @status IS NULL THROW 53215,N'Chi nhánh của lịch hẹn đã ngừng hoạt động.',1;
        IF @status<>'CONFIRMED' THROW 53208, N'Chỉ check-in lịch CONFIRMED.', 1;
        IF SYSUTCDATETIME()<DATEADD(MINUTE,-@early_minutes,@start_utc)
            THROW 53209, N'Bệnh nhân đến quá sớm so với cửa sổ check-in.', 1;
        IF SYSUTCDATETIME()>DATEADD(MINUTE,@late_minutes,@end_utc)
            THROW 53210, N'Đã quá cửa sổ check-in; cần xử lý ngoại lệ tại quầy.', 1;
        IF EXISTS (SELECT 1 FROM dbo.encounters WHERE appointment_id=@appointment_id AND status<>'CANCELLED')
            THROW 53211, N'Lịch đã có lượt khám.', 1;
        IF NOT EXISTS(
            SELECT 1 FROM dbo.doctors d JOIN dbo.employees e ON e.employee_id=d.employee_id
            WHERE d.doctor_id=@doctor_id AND d.is_active=1 AND e.is_active=1 AND e.employment_status='ACTIVE'
              AND (d.license_issued_date IS NULL OR d.license_issued_date<=@service_date)
              AND (d.license_expiry_date IS NULL OR d.license_expiry_date>=@service_date))
            THROW 53216,N'Bác sĩ ngừng hoạt động hoặc giấy phép không còn hiệu lực.',1;
        IF NOT EXISTS(SELECT 1 FROM dbo.doctor_branch_assignments
            WHERE doctor_id=@doctor_id AND branch_id=@branch_id AND is_active=1
              AND effective_from<=@service_date AND (effective_to IS NULL OR effective_to>=@service_date))
            THROW 53216,N'Bác sĩ không được phân công tại chi nhánh trong ngày khám.',1;
        IF NOT EXISTS(SELECT 1 FROM dbo.rooms WHERE room_id=@room_id AND branch_id=@branch_id AND is_active=1)
            THROW 53215,N'Phòng khám không còn hoạt động.',1;
        IF NOT EXISTS(SELECT 1 FROM dbo.doctor_services ds JOIN dbo.services svc ON svc.service_id=ds.service_id
            WHERE ds.doctor_id=@doctor_id AND ds.service_id=@service_id AND ds.is_active=1 AND svc.is_active=1)
            THROW 53217,N'Bác sĩ không còn thực hiện dịch vụ.',1;
        SELECT TOP(1) @unit_price=price_amount FROM dbo.service_branch_prices
        WHERE branch_id=@branch_id AND service_id=@service_id AND is_available=1
          AND effective_from<=@service_date AND (effective_to IS NULL OR effective_to>=@service_date)
        ORDER BY effective_from DESC;
        IF @unit_price IS NULL THROW 53218,N'Dịch vụ không có giá hiệu lực tại chi nhánh.',1;

        DECLARE @encounter_code varchar(40);
        EXEC dbo.sp_next_document_number @branch_id,'ENCOUNTER',@service_date,'LK',@encounter_code OUTPUT;
        INSERT dbo.encounters
            (encounter_code,appointment_id,branch_id,patient_id,attending_doctor_id,room_id,
             encounter_source,status,arrived_at_utc,chief_complaint,created_by_user_id,
             occupies_appointment,is_in_progress)
        VALUES
            (@encounter_code,@appointment_id,@branch_id,@patient_id,@doctor_id,@room_id,
             'APPOINTMENT','WAITING',SYSUTCDATETIME(),@complaint,@actor_user_id,1,0);
        SET @encounter_id=SCOPE_IDENTITY();

        INSERT dbo.encounter_services
            (encounter_id,service_id,service_code_snapshot,service_name_snapshot,
             service_type_snapshot,result_schema_snapshot_json,result_schema_snapshot_captured,
             quantity,unit_price_snapshot,status,ordered_by_user_id)
        SELECT @encounter_id,s.service_id,s.service_code,s.service_name,s.service_type,
               s.result_schema_json,1,1,@unit_price,'ORDERED',@actor_user_id
        FROM dbo.services s WHERE s.service_id=@service_id;

        UPDATE dbo.appointments
           SET status='CHECKED_IN',updated_at_utc=SYSUTCDATETIME()
         WHERE appointment_id=@appointment_id;

        EXEC dbo.sp_allocate_queue_ticket_internal
            @actor_user_id,@encounter_id,'GENERAL',@priority_level,
            @queue_ticket_id OUTPUT,@display_number OUTPUT,@arrival_id;

        UPDATE dbo.idempotency_requests
           SET status='COMPLETED',resource_type='ENCOUNTER',resource_id=@encounter_id,
               response_json=CONCAT(N'{"encounter_id":',@encounter_id,N'}'),completed_at_utc=SYSUTCDATETIME()
         WHERE actor_user_id=@actor_user_id AND operation_code='CHECK_IN_APPOINTMENT'
           AND idempotency_key=@idempotency_key;

        DECLARE @encounter_public_id uniqueidentifier=(SELECT public_id FROM dbo.encounters WHERE encounter_id=@encounter_id);
        DECLARE @queue_ticket_public_id uniqueidentifier=(SELECT public_id FROM dbo.queue_tickets WHERE queue_ticket_id=@queue_ticket_id);
        INSERT dbo.outbox_events(aggregate_type,aggregate_id,event_type,payload_json)
        VALUES('ENCOUNTER',CONVERT(varchar(36),@encounter_public_id),'APPOINTMENT_CHECKED_IN',
            CONCAT(N'{"encounterPublicId":"',CONVERT(varchar(36),@encounter_public_id),
                   N'","appointmentPublicId":"',CONVERT(varchar(36),@appointment_public_id),
                   N'","queueTicketPublicId":"',CONVERT(varchar(36),@queue_ticket_public_id),N'"}'));
        DECLARE @entity_id varchar(100)=CONVERT(varchar(36),@encounter_public_id);
        DECLARE @audit_json nvarchar(max)=CONCAT(N'{"appointmentPublicId":"',CONVERT(varchar(36),@appointment_public_id),
            N'","queueTicketPublicId":"',CONVERT(varchar(36),@queue_ticket_public_id),
            N'","queue":"',@display_number,N'","checkInEarlyMinutes":',@early_minutes,
            N',"checkInLateMinutes":',@late_minutes,N'}');
        EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'APPOINTMENT_CHECKED_IN',
             'ENCOUNTER',@entity_id,NULL,@audit_json;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_create_walk_in_encounter
    @actor_user_id bigint,
    @branch_id bigint,
    @patient_id bigint,
    @doctor_id bigint,
    @room_id bigint,
    @service_id bigint,
    @chief_complaint nvarchar(1000) = NULL,
    @priority_level tinyint = 0,
    @idempotency_key uniqueidentifier,
    @encounter_id bigint OUTPUT,
    @queue_ticket_id bigint OUTPUT,
    @display_number varchar(20) OUTPUT,
    @arrival_id bigint = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF @priority_level NOT BETWEEN 0 AND 9
        THROW 53201,N'Mức ưu tiên hàng đợi phải từ 0 đến 9.',1;
    IF NOT EXISTS(SELECT 1 FROM dbo.branches WHERE branch_id=@branch_id AND is_active=1)
        THROW 53215,N'Chi nhánh không tồn tại hoặc đã ngừng hoạt động.',1;
    EXEC dbo.sp_assert_permission @actor_user_id,'ENCOUNTERS_CREATE',@branch_id;
    DECLARE @request_hash binary(32)=HASHBYTES('SHA2_256',CONCAT(
        @branch_id,'|',@patient_id,'|',@doctor_id,'|',@room_id,'|',@service_id,'|',
        COALESCE(@chief_complaint,N''),'|',@priority_level));

    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @old_hash binary(32),@old_state varchar(20),@old_resource bigint;
        SELECT @old_hash=request_hash,@old_state=status,@old_resource=resource_id
        FROM dbo.idempotency_requests WITH (UPDLOCK,HOLDLOCK)
        WHERE actor_user_id=@actor_user_id AND operation_code='CREATE_WALK_IN'
          AND idempotency_key=@idempotency_key;
        IF @old_hash IS NOT NULL
        BEGIN
            IF @old_hash<>@request_hash THROW 53212,N'Idempotency key đã dùng với payload khác.',1;
            IF @old_state='COMPLETED'
            BEGIN
                SET @encounter_id=@old_resource;
                SELECT @queue_ticket_id=queue_ticket_id,@display_number=display_number
                FROM dbo.queue_tickets WHERE encounter_id=@encounter_id;
                COMMIT TRANSACTION; RETURN;
            END;
            THROW 53213,N'Yêu cầu walk-in đang được xử lý.',1;
        END;
        INSERT dbo.idempotency_requests
            (actor_user_id,operation_code,idempotency_key,request_hash,status,expires_at_utc)
        VALUES (@actor_user_id,'CREATE_WALK_IN',@idempotency_key,@request_hash,'PROCESSING',DATEADD(DAY,1,SYSUTCDATETIME()));

        IF NOT EXISTS (SELECT 1 FROM dbo.patients WITH (UPDLOCK,HOLDLOCK)
                       WHERE patient_id=@patient_id AND status='ACTIVE')
            THROW 53214,N'Bệnh nhân không hợp lệ.',1;
        IF NOT EXISTS (SELECT 1 FROM dbo.rooms WHERE room_id=@room_id AND branch_id=@branch_id AND is_active=1)
            THROW 53215,N'Phòng không thuộc chi nhánh hoặc ngừng hoạt động.',1;
        IF EXISTS (SELECT 1 FROM dbo.services svc CROSS JOIN dbo.rooms r
                   WHERE svc.service_id=@service_id AND r.room_id=@room_id
                     AND svc.service_type IN ('CONSULTATION','LAB','IMAGING','PROCEDURE','VACCINATION')
                     AND r.room_type <> CASE WHEN svc.service_type='VACCINATION' THEN 'PROCEDURE' ELSE svc.service_type END)
            THROW 53215,N'Phòng không phù hợp với loại dịch vụ.',1;
        DECLARE @business_date date;
        EXEC dbo.sp_get_branch_business_date @branch_id,NULL,@business_date OUTPUT;
        IF NOT EXISTS(
            SELECT 1 FROM dbo.doctors d JOIN dbo.employees e ON e.employee_id=d.employee_id
            WHERE d.doctor_id=@doctor_id AND d.is_active=1 AND e.is_active=1 AND e.employment_status='ACTIVE'
              AND (d.license_issued_date IS NULL OR d.license_issued_date<=@business_date)
              AND (d.license_expiry_date IS NULL OR d.license_expiry_date>=@business_date))
            THROW 53216,N'Bác sĩ ngừng hoạt động hoặc giấy phép không còn hiệu lực.',1;
        IF NOT EXISTS(SELECT 1 FROM dbo.doctor_branch_assignments
            WHERE doctor_id=@doctor_id AND branch_id=@branch_id AND is_active=1
              AND effective_from<=@business_date AND (effective_to IS NULL OR effective_to>=@business_date))
            THROW 53216,N'Bác sĩ không được phân công tại chi nhánh trong ngày tiếp nhận.',1;
        IF NOT EXISTS (SELECT 1 FROM dbo.doctor_services ds JOIN dbo.services svc ON svc.service_id=ds.service_id
                       WHERE ds.doctor_id=@doctor_id AND ds.service_id=@service_id
                         AND ds.is_active=1 AND svc.is_active=1)
            THROW 53217,N'Bác sĩ không thực hiện dịch vụ.',1;
        DECLARE @unit_price decimal(19,2);
        SELECT TOP(1) @unit_price=price_amount FROM dbo.service_branch_prices
        WHERE branch_id=@branch_id AND service_id=@service_id AND is_available=1
          AND effective_from<=@business_date AND (effective_to IS NULL OR effective_to>=@business_date)
        ORDER BY effective_from DESC;
        IF @unit_price IS NULL THROW 53218,N'Dịch vụ không có giá hiệu lực tại chi nhánh.',1;
        DECLARE @slot_id bigint,@slot_start_utc datetime2(3),
                @max_wait_minutes smallint=(SELECT walk_in_max_wait_minutes FROM dbo.branches WHERE branch_id=@branch_id);
        SELECT TOP (1) @slot_id=s.slot_id,@slot_start_utc=s.starts_at_utc
        FROM dbo.appointment_slots s WITH (UPDLOCK,READPAST,ROWLOCK)
        JOIN dbo.doctor_services ds ON ds.doctor_id=s.doctor_id AND ds.service_id=@service_id AND ds.is_active=1
        JOIN dbo.services svc ON svc.service_id=ds.service_id AND svc.is_active=1
        JOIN dbo.rooms r ON r.room_id=s.room_id AND r.is_active=1
        WHERE s.branch_id=@branch_id AND s.doctor_id=@doctor_id AND s.room_id=@room_id
          AND (svc.service_type NOT IN ('CONSULTATION','LAB','IMAGING','PROCEDURE','VACCINATION')
               OR r.room_type = CASE WHEN svc.service_type='VACCINATION' THEN 'PROCEDURE' ELSE svc.service_type END)
          AND s.service_date_local=@business_date AND s.status='OPEN'
          AND s.walk_in_encounter_id IS NULL
          AND s.starts_at_utc>=SYSUTCDATETIME()
          AND s.starts_at_utc<=DATEADD(MINUTE,@max_wait_minutes,SYSUTCDATETIME())
          AND COALESCE(ds.custom_duration_min,svc.default_duration_min)<=DATEDIFF(MINUTE,s.starts_at_utc,s.ends_at_utc)
          AND NOT EXISTS(SELECT 1 FROM dbo.appointments a WHERE a.slot_id=s.slot_id AND a.occupies_slot=1)
        ORDER BY s.starts_at_utc,s.slot_id;
        IF @slot_id IS NULL
            THROW 53268,N'Không còn giờ trống phù hợp trong thời gian chờ cho phép; hãy chọn bác sĩ/phòng khác hoặc đặt lịch.',1;
        IF EXISTS(SELECT 1 FROM dbo.appointments a WHERE a.patient_id=@patient_id AND a.occupies_slot=1
                  AND a.scheduled_start_utc<=(SELECT ends_at_utc FROM dbo.appointment_slots WHERE slot_id=@slot_id)
                  AND a.scheduled_end_utc>@slot_start_utc)
            THROW 53269,N'Bệnh nhân đã có lịch hẹn trong giờ này.',1;
        DECLARE @encounter_code varchar(40);
        EXEC dbo.sp_next_document_number @branch_id,'ENCOUNTER',@business_date,'LK',@encounter_code OUTPUT;
        INSERT dbo.encounters
            (encounter_code,appointment_id,branch_id,patient_id,attending_doctor_id,room_id,
             encounter_source,status,arrived_at_utc,chief_complaint,created_by_user_id,
             occupies_appointment,is_in_progress)
        VALUES
            (@encounter_code,NULL,@branch_id,@patient_id,@doctor_id,@room_id,
             'WALK_IN','WAITING',SYSUTCDATETIME(),@chief_complaint,@actor_user_id,1,0);
        SET @encounter_id=SCOPE_IDENTITY();
        UPDATE dbo.appointment_slots
           SET walk_in_encounter_id=@encounter_id,updated_at_utc=SYSUTCDATETIME()
         WHERE slot_id=@slot_id AND status='OPEN' AND walk_in_encounter_id IS NULL;
        IF @@ROWCOUNT<>1 THROW 53268,N'Giờ tiếp nhận vừa hết chỗ; vui lòng tải lại.',1;

        INSERT dbo.encounter_services
            (encounter_id,service_id,service_code_snapshot,service_name_snapshot,
             service_type_snapshot,result_schema_snapshot_json,result_schema_snapshot_captured,
             quantity,unit_price_snapshot,status,ordered_by_user_id)
        SELECT @encounter_id,s.service_id,s.service_code,s.service_name,s.service_type,
               s.result_schema_json,1,1,@unit_price,'ORDERED',@actor_user_id
        FROM dbo.services s WHERE s.service_id=@service_id AND s.is_active=1;
        IF @@ROWCOUNT=0 THROW 53218,N'Dịch vụ không tồn tại hoặc đã ngừng.',1;

        EXEC dbo.sp_allocate_queue_ticket_internal
            @actor_user_id,@encounter_id,'GENERAL',@priority_level,
            @queue_ticket_id OUTPUT,@display_number OUTPUT,@arrival_id;

        UPDATE dbo.idempotency_requests
           SET status='COMPLETED',resource_type='ENCOUNTER',resource_id=@encounter_id,
               response_json=CONCAT(N'{"encounter_id":',@encounter_id,N'}'),completed_at_utc=SYSUTCDATETIME()
         WHERE actor_user_id=@actor_user_id AND operation_code='CREATE_WALK_IN'
           AND idempotency_key=@idempotency_key;

        DECLARE @encounter_public_id uniqueidentifier=(SELECT public_id FROM dbo.encounters WHERE encounter_id=@encounter_id);
        DECLARE @queue_ticket_public_id uniqueidentifier=(SELECT public_id FROM dbo.queue_tickets WHERE queue_ticket_id=@queue_ticket_id);
        INSERT dbo.outbox_events(aggregate_type,aggregate_id,event_type,payload_json)
        VALUES('ENCOUNTER',CONVERT(varchar(36),@encounter_public_id),'WALK_IN_ENCOUNTER_CREATED',
            CONCAT(N'{"encounterPublicId":"',CONVERT(varchar(36),@encounter_public_id),
                   N'","queueTicketPublicId":"',CONVERT(varchar(36),@queue_ticket_public_id),N'"}'));
        DECLARE @entity_id varchar(100)=CONVERT(varchar(36),@encounter_public_id);
        DECLARE @audit_json nvarchar(max)=CONCAT(N'{"source":"WALK_IN","queueTicketPublicId":"',
            CONVERT(varchar(36),@queue_ticket_public_id),N'","queue":"',@display_number,N'"}');
        EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'WALK_IN_ENCOUNTER_CREATED',
             'ENCOUNTER',@entity_id,NULL,@audit_json;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_call_next_queue_ticket
    @actor_user_id bigint,
    @branch_id bigint,
    @queue_type varchar(20)='GENERAL',
    @queue_ticket_id bigint OUTPUT,
    @encounter_id bigint OUTPUT,
    @display_number varchar(20) OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF @queue_type NOT IN ('GENERAL','PRIORITY','LAB','PHARMACY')
        THROW 53201,N'Loại hàng đợi không hợp lệ.',1;
    DECLARE @doctor_only bit=0,@actor_doctor_id bigint;
    IF EXISTS (SELECT 1 FROM dbo.user_roles ur JOIN dbo.roles role ON role.role_id=ur.role_id
               WHERE ur.user_id=@actor_user_id AND role.role_code='DOCTOR' AND ur.is_active=1
                 AND ur.valid_from_utc<=SYSUTCDATETIME()
                 AND (ur.valid_to_utc IS NULL OR ur.valid_to_utc>SYSUTCDATETIME())
                 AND (ur.branch_id IS NULL OR ur.branch_id=@branch_id))
       AND NOT EXISTS (SELECT 1 FROM dbo.user_roles ur JOIN dbo.roles role ON role.role_id=ur.role_id
                       WHERE ur.user_id=@actor_user_id AND role.role_code IN ('ADMIN','MANAGER','RECEPTIONIST','NURSE')
                         AND ur.is_active=1 AND ur.valid_from_utc<=SYSUTCDATETIME()
                         AND (ur.valid_to_utc IS NULL OR ur.valid_to_utc>SYSUTCDATETIME())
                         AND (ur.branch_id IS NULL OR ur.branch_id=@branch_id))
    BEGIN
        SET @doctor_only=1;
        SELECT @actor_doctor_id=d.doctor_id FROM dbo.doctors d
        JOIN dbo.employees emp ON emp.employee_id=d.employee_id
        WHERE emp.user_id=@actor_user_id AND d.is_active=1 AND emp.is_active=1;
        IF @queue_type<>'GENERAL' OR @actor_doctor_id IS NULL
            THROW 53201,N'Bác sĩ chỉ được gọi hàng đợi khám của mình.',1;
        EXEC dbo.sp_assert_permission @actor_user_id,'ENCOUNTERS_CLINICAL',@branch_id;
    END
    ELSE EXEC dbo.sp_assert_permission @actor_user_id,'QUEUE_MANAGE',@branch_id;
    SET @queue_ticket_id=NULL; SET @encounter_id=NULL; SET @display_number=NULL;

    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @business_date date;
        EXEC dbo.sp_get_branch_business_date @branch_id,NULL,@business_date OUTPUT;
        SELECT TOP (1)
            @queue_ticket_id=qt.queue_ticket_id,@encounter_id=qt.encounter_id,
            @display_number=qt.display_number
        FROM dbo.queue_tickets qt WITH (UPDLOCK,READPAST,ROWLOCK)
        JOIN dbo.queue_sessions qs ON qs.queue_session_id=qt.queue_session_id
        JOIN dbo.encounters e ON e.encounter_id=qt.encounter_id AND e.status='WAITING'
        LEFT JOIN dbo.appointments a ON a.appointment_id=e.appointment_id
        LEFT JOIN dbo.appointment_slots ws ON ws.walk_in_encounter_id=e.encounter_id
        WHERE qs.branch_id=@branch_id AND qs.queue_date_local=@business_date
          AND qs.queue_type=@queue_type AND qs.status='OPEN' AND qt.status='WAITING'
          AND (@doctor_only=0 OR e.attending_doctor_id=@actor_doctor_id)
          AND e.arrived_at_utc IS NOT NULL
          AND (@queue_type<>'GENERAL' OR NOT EXISTS
              (SELECT 1 FROM dbo.queue_tickets busy
               JOIN dbo.encounters active_encounter ON active_encounter.encounter_id=busy.encounter_id
               JOIN dbo.queue_sessions busy_session ON busy_session.queue_session_id=busy.queue_session_id
               WHERE active_encounter.attending_doctor_id=e.attending_doctor_id
                 AND busy.queue_ticket_id<>qt.queue_ticket_id AND busy.status='CALLED'
                 AND busy_session.queue_date_local=@business_date AND busy_session.branch_id=@branch_id))
        ORDER BY qt.priority_level DESC,
                 CASE WHEN a.appointment_id IS NOT NULL THEN 0 ELSE 1 END,
                 COALESCE(a.scheduled_start_utc,ws.starts_at_utc,qt.issued_at_utc),
                 qt.issued_at_utc,qt.queue_number;

        IF @queue_ticket_id IS NOT NULL
        BEGIN
            UPDATE dbo.queue_tickets
               SET status='CALLED',called_at_utc=SYSUTCDATETIME(),called_by_user_id=@actor_user_id
             WHERE queue_ticket_id=@queue_ticket_id;
            DECLARE @queue_ticket_public_id uniqueidentifier=(SELECT public_id FROM dbo.queue_tickets WHERE queue_ticket_id=@queue_ticket_id);
            DECLARE @encounter_public_id uniqueidentifier=(SELECT public_id FROM dbo.encounters WHERE encounter_id=@encounter_id);
            INSERT dbo.outbox_events(aggregate_type,aggregate_id,event_type,payload_json)
            VALUES('QUEUE_TICKET',CONVERT(varchar(36),@queue_ticket_public_id),'QUEUE_TICKET_CALLED',
                CONCAT(N'{"queueTicketPublicId":"',CONVERT(varchar(36),@queue_ticket_public_id),
                       N'","encounterPublicId":"',CONVERT(varchar(36),@encounter_public_id),
                       N'","displayNumber":"',@display_number,N'"}'));
            DECLARE @entity_id varchar(100)=CONVERT(varchar(36),@queue_ticket_public_id);
            EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'QUEUE_TICKET_CALLED',
                 'QUEUE_TICKET',@entity_id;
        END;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_start_encounter
    @actor_user_id bigint,
    @encounter_id bigint,
    @room_id bigint = NULL,
    @queue_bypass_reason nvarchar(500) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @branch_id bigint,@doctor_id bigint,@doctor_user_id bigint;
    SELECT @branch_id=e.branch_id,@doctor_id=e.attending_doctor_id,@doctor_user_id=emp.user_id
    FROM dbo.encounters e
    JOIN dbo.doctors d ON d.doctor_id=e.attending_doctor_id
    JOIN dbo.employees emp ON emp.employee_id=d.employee_id
    WHERE e.encounter_id=@encounter_id;
    EXEC dbo.sp_assert_permission @actor_user_id,'ENCOUNTERS_CLINICAL',@branch_id;
    IF @doctor_user_id IS NULL OR @doctor_user_id<>@actor_user_id
        THROW 53219,N'Chỉ bác sĩ phụ trách có tài khoản đã liên kết mới được bắt đầu lượt khám.',1;
    DECLARE @business_date date;
    EXEC dbo.sp_get_branch_business_date @branch_id,NULL,@business_date OUTPUT;
    IF NOT EXISTS (SELECT 1 FROM dbo.doctors d
        JOIN dbo.employees emp ON emp.employee_id=d.employee_id
        JOIN dbo.doctor_branch_assignments dba ON dba.doctor_id=d.doctor_id AND dba.branch_id=@branch_id
        WHERE d.doctor_id=@doctor_id AND d.is_active=1 AND emp.is_active=1
          AND emp.employment_status='ACTIVE' AND dba.is_active=1
          AND (d.license_issued_date IS NULL OR d.license_issued_date<=@business_date)
          AND (d.license_expiry_date IS NULL OR d.license_expiry_date>=@business_date)
          AND dba.effective_from<=@business_date
          AND (dba.effective_to IS NULL OR dba.effective_to>=@business_date))
        THROW 53262,N'Bác sĩ không còn đủ điều kiện hành nghề tại chi nhánh.',1;

    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @status varchar(20),@appointment_id bigint,@current_room bigint;
        SELECT @status=status,@appointment_id=appointment_id,@current_room=room_id
        FROM dbo.encounters WITH (UPDLOCK,HOLDLOCK) WHERE encounter_id=@encounter_id;
        IF @status='IN_PROGRESS' BEGIN COMMIT TRANSACTION; RETURN; END;
        IF @status<>'WAITING' THROW 53220,N'Chỉ bắt đầu lượt khám đang WAITING.',1;
        IF @room_id IS NULL SET @room_id=@current_room;
        IF @room_id IS NULL OR NOT EXISTS
           (SELECT 1 FROM dbo.rooms WHERE room_id=@room_id AND branch_id=@branch_id AND is_active=1)
            THROW 53221,N'Phòng khám không hợp lệ.',1;
        INSERT dbo.encounter_staff_assignments
            (encounter_id,employee_id,assignment_role)
        SELECT @encounter_id,d.employee_id,'ATTENDING_DOCTOR'
        FROM dbo.doctors d WHERE d.doctor_id=@doctor_id
          AND NOT EXISTS (SELECT 1 FROM dbo.encounter_staff_assignments x
                          WHERE x.encounter_id=@encounter_id AND x.employee_id=d.employee_id
                            AND x.assignment_role='ATTENDING_DOCTOR' AND x.ended_at_utc IS NULL);

        DECLARE @queue_ticket_id bigint,@queue_ticket_public_id uniqueidentifier,
                @queue_session_id bigint,@queue_status varchar(20),@display_number varchar(20);
        SELECT @queue_ticket_id=queue_ticket_id,@queue_ticket_public_id=public_id,
               @queue_session_id=queue_session_id,@queue_status=status,@display_number=display_number
        FROM dbo.queue_tickets WITH (UPDLOCK,HOLDLOCK)
        WHERE encounter_id=@encounter_id;

        IF @queue_status='CALLED'
            UPDATE dbo.queue_tickets
               SET status='SERVING',service_started_at_utc=SYSUTCDATETIME()
             WHERE queue_ticket_id=@queue_ticket_id AND status='CALLED';
        ELSE IF @queue_status='WAITING'
        BEGIN
            SET @queue_bypass_reason=NULLIF(LTRIM(RTRIM(@queue_bypass_reason)),N'');
            IF @queue_bypass_reason IS NULL
                THROW 53256,N'Phải gọi số hàng đợi trước khi bắt đầu lượt khám.',1;
            IF LEN(@queue_bypass_reason)<10
                THROW 53265,N'Bắt buộc nhập lý do tối thiểu 10 ký tự khi bỏ qua bước gọi số.',1;
            EXEC dbo.sp_assert_permission @actor_user_id,'ENCOUNTERS_QUEUE_BYPASS',@branch_id;
            IF EXISTS
            (
                SELECT 1 FROM dbo.encounters due_encounter
                LEFT JOIN dbo.appointments due_appointment ON due_appointment.appointment_id=due_encounter.appointment_id
                LEFT JOIN dbo.appointment_slots due_slot ON due_slot.walk_in_encounter_id=due_encounter.encounter_id
                WHERE due_encounter.encounter_id=@encounter_id
                  AND COALESCE(due_appointment.scheduled_start_utc,due_slot.starts_at_utc,due_encounter.arrived_at_utc)
                      >DATEADD(MINUTE,10,SYSUTCDATETIME())
            ) THROW 53270,N'Chưa đến giờ gọi số của lượt khám.',1;

            DECLARE @next_queue_ticket_id bigint;
            SELECT TOP (1) @next_queue_ticket_id=qt.queue_ticket_id
            FROM dbo.queue_tickets qt WITH (UPDLOCK,HOLDLOCK,INDEX(IX_queue_tickets_next))
            JOIN dbo.queue_sessions next_session ON next_session.queue_session_id=qt.queue_session_id
              AND next_session.status='OPEN' AND next_session.queue_date_local=@business_date
            JOIN dbo.encounters next_encounter ON next_encounter.encounter_id=qt.encounter_id
              AND next_encounter.status='WAITING'
            LEFT JOIN dbo.appointments next_appointment ON next_appointment.appointment_id=next_encounter.appointment_id
            LEFT JOIN dbo.appointment_slots next_slot ON next_slot.walk_in_encounter_id=next_encounter.encounter_id
            WHERE qt.queue_session_id=@queue_session_id AND qt.status='WAITING'
              AND COALESCE(next_appointment.scheduled_start_utc,next_slot.starts_at_utc,qt.issued_at_utc)
                  <=DATEADD(MINUTE,10,SYSUTCDATETIME())
            ORDER BY qt.priority_level DESC,
                     CASE WHEN next_appointment.appointment_id IS NOT NULL THEN 0 ELSE 1 END,
                     COALESCE(next_appointment.scheduled_start_utc,next_slot.starts_at_utc,qt.issued_at_utc),
                     qt.issued_at_utc,qt.queue_number;
            IF @next_queue_ticket_id IS NULL OR @next_queue_ticket_id<>@queue_ticket_id
                THROW 53266,N'Không thể bỏ qua lượt có mức ưu tiên hoặc thứ tự FIFO cao hơn.',1;

            UPDATE dbo.queue_tickets
               SET status='SERVING',called_at_utc=COALESCE(called_at_utc,SYSUTCDATETIME()),
                   called_by_user_id=COALESCE(called_by_user_id,@actor_user_id),
                   service_started_at_utc=SYSUTCDATETIME()
             WHERE queue_ticket_id=@queue_ticket_id AND status='WAITING';

            DECLARE @bypass_encounter_public_id uniqueidentifier=(SELECT public_id FROM dbo.encounters WHERE encounter_id=@encounter_id);
            INSERT dbo.outbox_events(aggregate_type,aggregate_id,event_type,payload_json)
            VALUES('QUEUE_TICKET',CONVERT(varchar(36),@queue_ticket_public_id),'QUEUE_TICKET_CALL_BYPASSED',
                CONCAT(N'{"queueTicketPublicId":"',CONVERT(varchar(36),@queue_ticket_public_id),
                       N'","encounterPublicId":"',CONVERT(varchar(36),@bypass_encounter_public_id),
                       N'","displayNumber":"',STRING_ESCAPE(@display_number,'json'),N'"}'));
            DECLARE @bypass_entity_id varchar(100)=CONVERT(varchar(36),@queue_ticket_public_id);
            DECLARE @bypass_audit_json nvarchar(max)=CONCAT(N'{"encounterPublicId":"',
                CONVERT(varchar(36),@bypass_encounter_public_id),N'","reason":"',
                STRING_ESCAPE(@queue_bypass_reason,'json'),N'"}');
            EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'QUEUE_TICKET_CALL_BYPASSED',
                 'QUEUE_TICKET',@bypass_entity_id,NULL,@bypass_audit_json;
        END
        ELSE
            THROW 53256,N'Phải gọi số hàng đợi trước khi bắt đầu lượt khám.',1;
        DECLARE @room_lock int,@room_resource nvarchar(255)=CONCAT(N'room-serving:',@room_id);
        EXEC @room_lock=sys.sp_getapplock @Resource=@room_resource,@LockMode='Exclusive',
            @LockOwner='Transaction',@LockTimeout=10000;
        IF @room_lock<0 THROW 53221,N'Không thể khóa công suất phòng khám.',1;
        IF (SELECT COUNT(*) FROM dbo.encounters WITH (UPDLOCK,HOLDLOCK)
            WHERE room_id=@room_id AND is_in_progress=1)
            >=(SELECT capacity FROM dbo.rooms WHERE room_id=@room_id)
            THROW 53221,N'Phòng đã đủ số bệnh nhân đang khám.',1;
        IF @appointment_id IS NOT NULL
            UPDATE dbo.appointments SET status='IN_PROGRESS',updated_at_utc=SYSUTCDATETIME()
            WHERE appointment_id=@appointment_id AND status='CHECKED_IN';
        UPDATE dbo.encounters
           SET status='IN_PROGRESS',is_in_progress=1,room_id=@room_id,
               started_at_utc=SYSUTCDATETIME(),updated_at_utc=SYSUTCDATETIME()
         WHERE encounter_id=@encounter_id;

        DECLARE @encounter_public_id uniqueidentifier=(SELECT public_id FROM dbo.encounters WHERE encounter_id=@encounter_id);
        DECLARE @entity_id varchar(100)=CONVERT(varchar(36),@encounter_public_id);
        EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'ENCOUNTER_STARTED','ENCOUNTER',@entity_id;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_reception_branches
    @actor_user_id bigint
AS
BEGIN
    SET NOCOUNT ON;
    SELECT CONVERT(varchar(36),b.public_id) AS publicId,b.branch_code AS code,b.branch_name AS name,
           b.timezone_name AS timezoneName,b.medical_license_no AS medicalLicenseNo,
           b.phone,b.email,b.address_line AS addressLine,b.ward,b.district,b.province
    FROM dbo.branches b
    WHERE b.is_active=1 AND EXISTS(
        SELECT 1 FROM dbo.v_clinic_principal_v1 p
        WHERE p.user_id=@actor_user_id AND p.permission_code IN ('QUEUE_MANAGE','ENCOUNTERS_CREATE')
          AND (p.role_branch_id IS NULL OR p.role_branch_id=b.branch_id))
    ORDER BY b.branch_name;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_audit_branches
    @actor_user_id bigint
AS
BEGIN
    SET NOCOUNT ON;
    SELECT CONVERT(varchar(36),b.public_id) AS publicId,b.branch_name AS name,
           b.timezone_name AS timezoneName,b.is_active AS isActive
    FROM dbo.branches b
    WHERE EXISTS (
        SELECT 1 FROM dbo.v_clinic_principal_v1 p
        WHERE p.user_id=@actor_user_id AND p.permission_code='AUDIT_VIEW'
          AND (p.role_branch_id IS NULL OR p.role_branch_id=b.branch_id))
    ORDER BY b.branch_name;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_list_audit_events
    @actor_user_id bigint,
    @branch_public_id uniqueidentifier,
    @from_date date,
    @to_date date,
    @action_code varchar(100)=NULL,
    @page int=1,
    @page_size int=50
AS
BEGIN
    SET NOCOUNT ON;
    IF @from_date IS NULL OR @to_date IS NULL OR @from_date>@to_date
       OR @to_date='99991231' OR DATEDIFF(DAY,@from_date,@to_date)>30
       OR @page IS NULL OR @page_size IS NULL
       OR @page NOT BETWEEN 1 AND 100 OR @page_size NOT BETWEEN 1 AND 100
       OR (@action_code IS NOT NULL AND (LEN(@action_code)<3 OR LEN(@action_code)>100))
        THROW 53960,N'Bộ lọc nhật ký không hợp lệ hoặc vượt quá 31 ngày.',1;
    DECLARE @branch_id bigint,@timezone sysname;
    SELECT @branch_id=branch_id,@timezone=timezone_name
    FROM dbo.branches WHERE public_id=@branch_public_id;
    IF @branch_id IS NULL THROW 53750,N'Chi nhánh không tồn tại.',1;
    EXEC dbo.sp_assert_permission @actor_user_id,'AUDIT_VIEW',@branch_id;

    DECLARE @from_utc datetime2(3)=CONVERT(datetime2(3),
            (CONVERT(datetime2(0),@from_date) AT TIME ZONE @timezone) AT TIME ZONE 'UTC'),
            @to_utc datetime2(3)=CONVERT(datetime2(3),
            (CONVERT(datetime2(0),DATEADD(DAY,1,@to_date)) AT TIME ZONE @timezone) AT TIME ZONE 'UTC');

    SELECT COUNT_BIG(*) AS total
    FROM dbo.audit_logs al
    WHERE al.branch_id=@branch_id AND al.occurred_at_utc>=@from_utc AND al.occurred_at_utc<@to_utc
      AND (@action_code IS NULL OR al.action_code=@action_code);

    SELECT CONVERT(varchar(20),al.audit_log_id) AS id,al.occurred_at_utc AS occurredAtUtc,
           al.action_code AS actionCode,al.entity_type AS entityType,al.entity_id AS entityId,
           u.display_name AS actorName,CONVERT(varchar(36),al.request_id) AS requestId
    FROM dbo.audit_logs al
    LEFT JOIN dbo.users u ON u.user_id=al.actor_user_id
    WHERE al.branch_id=@branch_id AND al.occurred_at_utc>=@from_utc AND al.occurred_at_utc<@to_utc
      AND (@action_code IS NULL OR al.action_code=@action_code)
    ORDER BY al.audit_log_id DESC
    OFFSET (@page-1)*@page_size ROWS FETCH NEXT @page_size ROWS ONLY;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_delivery_workspace
    @actor_user_id bigint,
    @kind varchar(20),
    @state varchar(20),
    @page int=1,
    @page_size int=25
AS
BEGIN
    SET NOCOUNT ON;
    EXEC dbo.sp_assert_permission @actor_user_id,'DELIVERY_VIEW',NULL;
    IF @kind NOT IN ('OUTBOX','NOTIFICATION') OR @state NOT IN ('DEAD','RETRYING')
       OR @page NOT BETWEEN 1 AND 100 OR @page_size NOT BETWEEN 1 AND 100
       OR @kind IS NULL OR @state IS NULL OR @page IS NULL OR @page_size IS NULL
        THROW 53980,N'Bộ lọc xử lý nền không hợp lệ.',1;

    SELECT
      (SELECT COUNT_BIG(*) FROM dbo.outbox_events
       WHERE published_at_utc IS NULL AND dead_lettered_at_utc IS NULL) AS outboxPending,
      (SELECT COUNT_BIG(*) FROM dbo.outbox_events
       WHERE published_at_utc IS NULL AND dead_lettered_at_utc IS NULL AND last_error IS NOT NULL) AS outboxRetrying,
      (SELECT COUNT_BIG(*) FROM dbo.outbox_events WHERE dead_lettered_at_utc IS NOT NULL) AS outboxDead,
      (SELECT COUNT_BIG(*) FROM dbo.notifications
       WHERE status IN ('PENDING','PROCESSING') AND dead_lettered_at_utc IS NULL) AS notificationPending,
      (SELECT COUNT_BIG(*) FROM dbo.notifications
       WHERE status IN ('PENDING','PROCESSING') AND dead_lettered_at_utc IS NULL AND retry_count>0) AS notificationRetrying,
      (SELECT COUNT_BIG(*) FROM dbo.notifications
       WHERE status='FAILED' AND dead_lettered_at_utc IS NOT NULL) AS notificationDead;

    IF @kind='OUTBOX'
    BEGIN
      SELECT COUNT_BIG(*) AS total FROM dbo.outbox_events
      WHERE published_at_utc IS NULL AND
        ((@state='DEAD' AND dead_lettered_at_utc IS NOT NULL) OR
         (@state='RETRYING' AND dead_lettered_at_utc IS NULL AND last_error IS NOT NULL));
      SELECT CONVERT(varchar(36),event_id) AS id,event_type AS category,
        occurred_at_utc AS createdAtUtc,next_attempt_at_utc AS nextAttemptAtUtc,
        attempt_count AS attemptCount,dead_lettered_at_utc AS deadLetteredAtUtc
      FROM dbo.outbox_events
      WHERE published_at_utc IS NULL AND
        ((@state='DEAD' AND dead_lettered_at_utc IS NOT NULL) OR
         (@state='RETRYING' AND dead_lettered_at_utc IS NULL AND last_error IS NOT NULL))
      ORDER BY outbox_event_id DESC
      OFFSET (@page-1)*@page_size ROWS FETCH NEXT @page_size ROWS ONLY;
    END
    ELSE
    BEGIN
      SELECT COUNT_BIG(*) AS total FROM dbo.notifications
      WHERE (@state='DEAD' AND status='FAILED' AND dead_lettered_at_utc IS NOT NULL) OR
        (@state='RETRYING' AND dead_lettered_at_utc IS NULL
         AND status IN ('PENDING','PROCESSING') AND retry_count>0);
      SELECT CONVERT(varchar(36),public_id) AS id,
        CONCAT(channel,': ',template_code) AS category,
        created_at_utc AS createdAtUtc,next_attempt_at_utc AS nextAttemptAtUtc,
        retry_count AS attemptCount,dead_lettered_at_utc AS deadLetteredAtUtc
      FROM dbo.notifications
      WHERE (@state='DEAD' AND status='FAILED' AND dead_lettered_at_utc IS NOT NULL) OR
        (@state='RETRYING' AND dead_lettered_at_utc IS NULL
         AND status IN ('PENDING','PROCESSING') AND retry_count>0)
      ORDER BY notification_id DESC
      OFFSET (@page-1)*@page_size ROWS FETCH NEXT @page_size ROWS ONLY;
    END;

    SELECT TOP (20) CONVERT(varchar(20),al.audit_log_id) AS id,
      al.action_code AS actionCode,al.entity_id AS targetId,
      al.occurred_at_utc AS occurredAtUtc,u.display_name AS actorName
    FROM dbo.audit_logs al
    LEFT JOIN dbo.users u ON u.user_id=al.actor_user_id
    WHERE al.branch_id IS NULL AND al.action_code IN
      ('OUTBOX_EVENT_RETRIED','NOTIFICATION_RETRIED','NOTIFICATION_RESOLVED')
    ORDER BY al.audit_log_id DESC;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_retry_outbox_event
    @actor_user_id bigint,
    @event_id uniqueidentifier,
    @reason nvarchar(500)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    EXEC dbo.sp_assert_permission @actor_user_id,'DELIVERY_RETRY',NULL;
    IF @event_id IS NULL OR NULLIF(LTRIM(RTRIM(@reason)),N'') IS NULL
       OR LEN(@reason)>500
        THROW 53980,N'Thiếu mã sự kiện hoặc lý do gửi lại.',1;

    BEGIN TRY
      BEGIN TRANSACTION;
      DECLARE @attempt smallint,@dead_at datetime2(3),@published_at datetime2(3),
              @locked_until datetime2(3),@category varchar(100);
      SELECT @attempt=attempt_count,@dead_at=dead_lettered_at_utc,
             @published_at=published_at_utc,@locked_until=locked_until_utc,@category=event_type
      FROM dbo.outbox_events WITH (UPDLOCK,HOLDLOCK) WHERE event_id=@event_id;
      IF @attempt IS NULL THROW 53981,N'Không tìm thấy sự kiện.',1;
      IF @dead_at IS NULL OR @published_at IS NOT NULL
         OR (@locked_until IS NOT NULL AND @locked_until>=SYSUTCDATETIME())
          THROW 53982,N'Sự kiện không ở trạng thái có thể gửi lại.',1;

      UPDATE dbo.outbox_events SET attempt_count=0,dead_lettered_at_utc=NULL,
        next_attempt_at_utc=SYSUTCDATETIME(),locked_by=NULL,locked_until_utc=NULL,
        last_error=NULL WHERE event_id=@event_id;
      DECLARE @event_id_text varchar(36)=CONVERT(varchar(36),@event_id);
      DECLARE @details nvarchar(max)=(SELECT @category AS eventType,@attempt AS previousAttempts,
        @reason AS reason FOR JSON PATH,WITHOUT_ARRAY_WRAPPER);
      EXEC dbo.sp_write_audit @actor_user_id,NULL,'OUTBOX_EVENT_RETRIED','OUTBOX_EVENT',
        @event_id_text,NULL,@details;
      COMMIT TRANSACTION;
      SELECT CONVERT(varchar(36),@event_id) AS id,'QUEUED' AS status;
    END TRY
    BEGIN CATCH
      IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
      THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_retry_notification
    @actor_user_id bigint,
    @notification_id uniqueidentifier,
    @reason nvarchar(500)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    EXEC dbo.sp_assert_permission @actor_user_id,'DELIVERY_RETRY',NULL;
    IF @notification_id IS NULL OR NULLIF(LTRIM(RTRIM(@reason)),N'') IS NULL
       OR LEN(@reason)>500
        THROW 53980,N'Thiếu mã thông báo hoặc lý do gửi lại.',1;

    BEGIN TRY
      BEGIN TRANSACTION;
      DECLARE @status varchar(20),@dead_at datetime2(3),@sent_at datetime2(3),
        @locked_until datetime2(3),@attempt smallint,@channel varchar(20),
        @recipient nvarchar(254),@template varchar(50),@source_event_id uniqueidentifier,
        @notification_patient_id bigint;
      SELECT @status=status,@dead_at=dead_lettered_at_utc,@sent_at=sent_at_utc,
        @locked_until=locked_until_utc,@attempt=retry_count,@channel=channel,
        @recipient=recipient,@template=template_code,@source_event_id=source_event_id,
        @notification_patient_id=patient_id
      FROM dbo.notifications WITH (UPDLOCK,HOLDLOCK) WHERE public_id=@notification_id;
      IF @status IS NULL THROW 53981,N'Không tìm thấy thông báo.',1;
      IF @status<>'FAILED' OR @dead_at IS NULL OR @sent_at IS NOT NULL
         OR (@locked_until IS NOT NULL AND @locked_until>=SYSUTCDATETIME())
          THROW 53982,N'Thông báo không ở trạng thái có thể gửi lại.',1;

      DECLARE @event_type varchar(100),@aggregate_id varchar(100),@event_payload nvarchar(max),
        @event_sequence bigint;
      SELECT @event_type=event_type,@aggregate_id=aggregate_id,
        @event_payload=payload_json,@event_sequence=outbox_event_id
      FROM dbo.outbox_events WHERE event_id=@source_event_id;
      DECLARE @appointment_status varchar(20),@scheduled_start datetime2(3),
        @hold_expires datetime2(3),@slot_id uniqueidentifier,
        @patient_status varchar(20),@patient_email varchar(254),@patient_phone varchar(20),
        @appointment_patient_id bigint;
      SELECT @appointment_status=a.status,@scheduled_start=a.scheduled_start_utc,
        @hold_expires=a.hold_expires_at_utc,@slot_id=s.public_id,
        @patient_status=p.status,@patient_email=p.email,@patient_phone=p.phone,
        @appointment_patient_id=a.patient_id
      FROM dbo.appointments a WITH (UPDLOCK,HOLDLOCK)
      JOIN dbo.patients p WITH (HOLDLOCK) ON p.patient_id=a.patient_id
      JOIN dbo.appointment_slots s ON s.slot_id=a.slot_id
      WHERE a.public_id=TRY_CONVERT(uniqueidentifier,@aggregate_id);

      DECLARE @now datetime2(3)=SYSUTCDATETIME();
      IF @appointment_status IS NULL OR @patient_status<>'ACTIVE'
         OR @notification_patient_id IS NULL OR @notification_patient_id<>@appointment_patient_id
         OR @event_type IS NULL OR @event_sequence IS NULL
         OR @event_type NOT IN ('APPOINTMENT_CREATED','APPOINTMENT_CONFIRMED',
           'APPOINTMENT_RESCHEDULED','APPOINTMENT_CANCELLED','APPOINTMENT_EXPIRED',
           'APPOINTMENT_REMINDER_DUE')
         OR @template<>CASE WHEN @event_type='APPOINTMENT_REMINDER_DUE'
           THEN 'APPOINTMENT_REMINDER' ELSE @event_type END
         OR @channel NOT IN ('EMAIL','SMS')
         OR (@channel='EMAIL' AND (@patient_email IS NULL OR @recipient<>@patient_email))
         OR (@channel='SMS' AND (@patient_phone IS NULL OR @recipient<>@patient_phone))
         OR (@event_type='APPOINTMENT_CREATED' AND
           (@appointment_status<>'PENDING' OR @hold_expires IS NULL OR @hold_expires<=@now))
         OR (@event_type='APPOINTMENT_CONFIRMED' AND
           (@appointment_status<>'CONFIRMED' OR @scheduled_start<=@now))
         OR (@event_type='APPOINTMENT_RESCHEDULED' AND
          (@appointment_status<>'CONFIRMED' OR @scheduled_start<=@now OR
            TRY_CONVERT(uniqueidentifier,JSON_VALUE(@event_payload,'$.newSlotPublicId')) IS NULL OR
            TRY_CONVERT(uniqueidentifier,JSON_VALUE(@event_payload,'$.newSlotPublicId'))<>@slot_id))
         OR (@event_type='APPOINTMENT_REMINDER_DUE' AND
          (@appointment_status<>'CONFIRMED' OR @scheduled_start<=@now OR
            TRY_CONVERT(datetime2(3),JSON_VALUE(@event_payload,'$.scheduledStartUtc')) IS NULL OR
            TRY_CONVERT(datetime2(3),JSON_VALUE(@event_payload,'$.scheduledStartUtc'))<>@scheduled_start))
         OR (@event_type='APPOINTMENT_CANCELLED' AND @appointment_status<>'CANCELLED')
         OR (@event_type='APPOINTMENT_EXPIRED' AND @appointment_status<>'EXPIRED')
         OR EXISTS (SELECT 1 FROM dbo.outbox_events later
           WHERE later.aggregate_type='APPOINTMENT' AND later.aggregate_id=@aggregate_id
             AND later.outbox_event_id>@event_sequence
             AND later.event_type IN ('APPOINTMENT_RESCHEDULED','APPOINTMENT_CANCELLED','APPOINTMENT_EXPIRED'))
          THROW 53983,N'Thông báo không còn phù hợp với lịch hẹn hoặc địa chỉ nhận hiện tại.',1;

      UPDATE dbo.notifications SET status='PENDING',retry_count=0,dead_lettered_at_utc=NULL,
        next_attempt_at_utc=@now,locked_by=NULL,locked_until_utc=NULL,last_error=NULL
      WHERE public_id=@notification_id;
      DECLARE @notification_id_text varchar(36)=CONVERT(varchar(36),@notification_id);
      DECLARE @details nvarchar(max)=(SELECT @template AS templateCode,@attempt AS previousAttempts,
        @reason AS reason FOR JSON PATH,WITHOUT_ARRAY_WRAPPER);
      EXEC dbo.sp_write_audit @actor_user_id,NULL,'NOTIFICATION_RETRIED','NOTIFICATION',
        @notification_id_text,NULL,@details;
      COMMIT TRANSACTION;
      SELECT @notification_id_text AS id,'QUEUED' AS status;
    END TRY
    BEGIN CATCH
      IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
      THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_resolve_notification
    @actor_user_id bigint,
    @notification_id uniqueidentifier,
    @reason nvarchar(500)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    EXEC dbo.sp_assert_permission @actor_user_id,'DELIVERY_RESOLVE',NULL;
    IF @notification_id IS NULL OR NULLIF(LTRIM(RTRIM(@reason)),N'') IS NULL
       OR LEN(@reason)>500
        THROW 53980,N'Thiếu mã thông báo hoặc lý do đóng.',1;

    BEGIN TRY
      BEGIN TRANSACTION;
      DECLARE @status varchar(20),@dead_at datetime2(3),@sent_at datetime2(3),
        @locked_until datetime2(3),@attempt smallint,@template varchar(50);
      SELECT @status=status,@dead_at=dead_lettered_at_utc,@sent_at=sent_at_utc,
        @locked_until=locked_until_utc,@attempt=retry_count,@template=template_code
      FROM dbo.notifications WITH (UPDLOCK,HOLDLOCK) WHERE public_id=@notification_id;
      IF @status IS NULL THROW 53981,N'Không tìm thấy thông báo.',1;
      IF @status<>'FAILED' OR @dead_at IS NULL OR @sent_at IS NOT NULL
         OR (@locked_until IS NOT NULL AND @locked_until>=SYSUTCDATETIME())
          THROW 53982,N'Thông báo không ở trạng thái có thể đóng.',1;

      UPDATE dbo.notifications SET status='CANCELLED',
        locked_by=NULL,locked_until_utc=NULL WHERE public_id=@notification_id;
      DECLARE @notification_id_text varchar(36)=CONVERT(varchar(36),@notification_id);
      DECLARE @details nvarchar(max)=(SELECT @template AS templateCode,@attempt AS previousAttempts,
        @reason AS reason FOR JSON PATH,WITHOUT_ARRAY_WRAPPER);
      EXEC dbo.sp_write_audit @actor_user_id,NULL,'NOTIFICATION_RESOLVED','NOTIFICATION',
        @notification_id_text,NULL,@details;
      COMMIT TRANSACTION;
      SELECT @notification_id_text AS id,'RESOLVED' AS status;
    END TRY
    BEGIN CATCH
      IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
      THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_public_queue_board
    @branch_public_id uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @branch_id bigint=(SELECT branch_id FROM dbo.branches WHERE public_id=@branch_public_id AND is_active=1),
            @business_date date;
    IF @branch_id IS NULL THROW 53750,N'Chi nhánh không tồn tại hoặc đã ngừng hoạt động.',1;
    EXEC dbo.sp_get_branch_business_date @branch_id,NULL,@business_date OUTPUT;

    SELECT CONVERT(varchar(36),public_id) AS publicId,branch_name AS name,@business_date AS businessDate
    FROM dbo.branches WHERE branch_id=@branch_id;

    ;WITH board AS
    (
        SELECT qt.display_number AS displayNumber,qt.status,r.room_name AS roomName,
               qt.called_at_utc AS calledAtUtc,CONVERT(varchar(12),'EXAM') AS stage,
               CONVERT(varchar(10),'EXAM') AS lane,CONVERT(bigint,qt.queue_number) AS sortNumber
        FROM dbo.queue_tickets qt
        JOIN dbo.queue_sessions qs ON qs.queue_session_id=qt.queue_session_id
        JOIN dbo.encounters e ON e.encounter_id=qt.encounter_id
        LEFT JOIN dbo.rooms r ON r.room_id=e.room_id AND r.branch_id=@branch_id
        WHERE qs.branch_id=@branch_id AND qs.queue_date_local=@business_date
          AND qs.queue_type='GENERAL' AND qs.status='OPEN'
          AND qt.status IN ('WAITING','CALLED','SERVING')
        UNION ALL
        SELECT ra.display_number,ra.status,
               CONVERT(nvarchar(150),CASE WHEN ra.arrival_channel='ONLINE' THEN N'Quầy online' ELSE N'Quầy trực tiếp' END),
               ra.called_at_utc,CONVERT(varchar(12),'RECEPTION'),ra.arrival_channel,ra.call_order
        FROM dbo.reception_arrivals ra JOIN dbo.queue_sessions qs ON qs.queue_session_id=ra.queue_session_id
        WHERE qs.branch_id=@branch_id AND qs.queue_date_local=@business_date
          AND qs.queue_type='GENERAL' AND qs.status='OPEN' AND ra.status IN ('WAITING','CALLED')
    ), ranked AS
    (
        SELECT board.*,ROW_NUMBER() OVER (PARTITION BY board.status,board.lane ORDER BY
            CASE WHEN board.status='WAITING' THEN board.sortNumber END ASC,
            board.calledAtUtc DESC,board.sortNumber DESC) AS rowNumber
        FROM board
    )
    SELECT displayNumber,status,roomName,calledAtUtc,stage FROM ranked WHERE rowNumber<=12
    ORDER BY CASE status WHEN 'CALLED' THEN 0 WHEN 'SERVING' THEN 1 ELSE 2 END,
             CASE WHEN status='WAITING' THEN lane END,
             CASE WHEN status='WAITING' THEN sortNumber END ASC,calledAtUtc DESC,sortNumber DESC;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_get_reception
    @actor_user_id bigint,
    @branch_public_id uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @branch_id bigint=(SELECT branch_id FROM dbo.branches WHERE public_id=@branch_public_id AND is_active=1),
            @business_date date;
    IF @branch_id IS NULL THROW 53750,N'Chi nhánh không tồn tại hoặc đã ngừng hoạt động.',1;
    EXEC dbo.sp_assert_permission @actor_user_id,'QUEUE_MANAGE',@branch_id;
    EXEC dbo.sp_get_branch_business_date @branch_id,NULL,@business_date OUTPUT;

    SELECT CONVERT(varchar(36),b.public_id) AS publicId,b.branch_code AS code,b.branch_name AS name,
           b.timezone_name AS timezoneName,b.medical_license_no AS medicalLicenseNo,
           b.phone,b.email,b.address_line AS addressLine,b.ward,b.district,b.province,
           @business_date AS businessDate,
           COALESCE((SELECT qs.status FROM dbo.queue_sessions qs WHERE qs.branch_id=@branch_id
             AND qs.queue_date_local=@business_date AND qs.queue_type='GENERAL'),'NONE') AS queueSessionStatus,
           COALESCE((SELECT qs.last_number FROM dbo.queue_sessions qs WHERE qs.branch_id=@branch_id
             AND qs.queue_date_local=@business_date AND qs.queue_type='GENERAL'),0) AS queueLastNumber,
           ((SELECT COUNT(*) FROM dbo.queue_tickets qt JOIN dbo.queue_sessions qs ON qs.queue_session_id=qt.queue_session_id
             WHERE qs.branch_id=@branch_id AND qs.queue_date_local=@business_date AND qs.queue_type='GENERAL'
               AND qt.status IN ('WAITING','CALLED','SERVING','SKIPPED'))
            +(SELECT COUNT(*) FROM dbo.reception_arrivals ra JOIN dbo.queue_sessions qs ON qs.queue_session_id=ra.queue_session_id
              WHERE qs.branch_id=@branch_id AND qs.queue_date_local=@business_date AND qs.queue_type='GENERAL'
                AND ra.status IN ('WAITING','CALLED'))) AS openTicketCount,
           (SELECT COUNT(*) FROM dbo.appointments a JOIN dbo.appointment_slots s ON s.slot_id=a.slot_id
             WHERE a.branch_id=@branch_id AND s.service_date_local=@business_date
               AND a.status IN ('PENDING','CONFIRMED','CHECKED_IN','IN_PROGRESS')) AS activeAppointmentCount,
           b.check_in_early_minutes AS checkInEarlyMinutes,
           b.check_in_late_minutes AS checkInLateMinutes,b.walk_in_max_wait_minutes AS walkInMaxWaitMinutes
    FROM dbo.branches b WHERE b.branch_id=@branch_id;

    SELECT CONVERT(varchar(36),qt.public_id) AS publicId,CONVERT(varchar(36),e.public_id) AS encounterPublicId,
           qt.display_number AS displayNumber,qt.priority_level AS priorityLevel,qt.status,
           qt.issued_at_utc AS issuedAtUtc,qt.called_at_utc AS calledAtUtc,
           COALESCE(a.scheduled_start_utc,walk_slot.starts_at_utc) AS plannedStartUtc,
           CONVERT(char(5),COALESCE(appointment_slot.start_time_local,walk_slot.start_time_local),108) AS plannedStartTimeLocal,
           CASE WHEN e.status='WAITING' AND e.arrived_at_utc IS NOT NULL
                AND NOT EXISTS(SELECT 1 FROM dbo.queue_tickets busy
                  JOIN dbo.encounters active_encounter ON active_encounter.encounter_id=busy.encounter_id
                  JOIN dbo.queue_sessions busy_session ON busy_session.queue_session_id=busy.queue_session_id
                  WHERE active_encounter.attending_doctor_id=e.attending_doctor_id
                    AND busy.queue_ticket_id<>qt.queue_ticket_id AND busy.status='CALLED'
                    AND busy_session.queue_date_local=@business_date AND busy_session.branch_id=@branch_id)
                THEN CONVERT(bit,1) ELSE CONVERT(bit,0) END AS eligibleToCall,
           CASE WHEN COALESCE(a.scheduled_start_utc,walk_slot.starts_at_utc,qt.issued_at_utc)<=SYSUTCDATETIME() THEN 0
                ELSE DATEDIFF(MINUTE,SYSUTCDATETIME(),COALESCE(a.scheduled_start_utc,walk_slot.starts_at_utc,qt.issued_at_utc)) END AS estimatedWaitMinutes,
           qt.service_started_at_utc AS serviceStartedAtUtc,e.encounter_code AS encounterCode,
           e.encounter_source AS encounterSource,a.booking_channel AS bookingChannel,
           CONVERT(varchar(36),p.public_id) AS patientPublicId,p.patient_code AS patientCode,
           p.full_name AS patientName,p.date_of_birth AS patientDateOfBirth,p.gender AS patientGender,
           p.phone AS patientPhone,CONVERT(varchar(36),d.public_id) AS doctorPublicId,
           emp.full_name AS doctorName,CONVERT(varchar(36),r.public_id) AS roomPublicId,r.room_name AS roomName,
           initial_service.initialServiceCode,initial_service.initialServiceName,
           initial_service.initialServiceQuantity,initial_service.initialServiceUnitPrice,
           initial_service.initialServiceLineTotal,initial_service.initialServiceCurrencyCode
    FROM dbo.queue_tickets qt JOIN dbo.queue_sessions qs ON qs.queue_session_id=qt.queue_session_id
    JOIN dbo.encounters e ON e.encounter_id=qt.encounter_id JOIN dbo.patients p ON p.patient_id=e.patient_id
    JOIN dbo.doctors d ON d.doctor_id=e.attending_doctor_id JOIN dbo.employees emp ON emp.employee_id=d.employee_id
    LEFT JOIN dbo.appointments a ON a.appointment_id=e.appointment_id
    LEFT JOIN dbo.appointment_slots appointment_slot ON appointment_slot.slot_id=a.slot_id
    LEFT JOIN dbo.appointment_slots walk_slot ON walk_slot.walk_in_encounter_id=e.encounter_id
    LEFT JOIN dbo.rooms r ON r.room_id=e.room_id
    OUTER APPLY
    (
        SELECT TOP (1) es.service_code_snapshot AS initialServiceCode,
               es.service_name_snapshot AS initialServiceName,
               CONVERT(varchar(30),es.quantity) AS initialServiceQuantity,
               CONVERT(varchar(30),es.unit_price_snapshot) AS initialServiceUnitPrice,
               CONVERT(varchar(30),es.line_amount) AS initialServiceLineTotal,
               CONVERT(varchar(3),'VND') AS initialServiceCurrencyCode
        FROM dbo.encounter_services es
        WHERE es.encounter_id=e.encounter_id
        ORDER BY es.ordered_at_utc,es.encounter_service_id
    ) initial_service
    WHERE qs.branch_id=@branch_id AND qs.queue_date_local=@business_date AND qs.queue_type='GENERAL'
      AND qs.status='OPEN' AND qt.status IN ('WAITING','CALLED','SERVING','SKIPPED')
    ORDER BY CASE qt.status WHEN 'SERVING' THEN 0 WHEN 'CALLED' THEN 1 WHEN 'WAITING' THEN 2 ELSE 3 END,
             qt.priority_level DESC,COALESCE(a.scheduled_start_utc,walk_slot.starts_at_utc),qt.issued_at_utc,qt.queue_number;

    SELECT CONVERT(varchar(36),a.public_id) AS publicId,a.appointment_code AS code,
           CONVERT(varchar(36),p.public_id) AS patientPublicId,p.patient_code AS patientCode,p.full_name AS patientName,
           CONVERT(varchar(36),d.public_id) AS doctorPublicId,emp.full_name AS doctorName,
           CONVERT(varchar(36),svc.public_id) AS servicePublicId,svc.service_name AS serviceName,
           CONVERT(varchar(36),r.public_id) AS roomPublicId,r.room_name AS roomName,
           a.scheduled_start_utc AS scheduledStartUtc,a.scheduled_end_utc AS scheduledEndUtc,
           CONVERT(char(5),sl.start_time_local,108) AS startTimeLocal,a.chief_complaint AS chiefComplaint
    FROM dbo.appointments a JOIN dbo.appointment_slots sl ON sl.slot_id=a.slot_id
    JOIN dbo.patients p ON p.patient_id=a.patient_id JOIN dbo.doctors d ON d.doctor_id=a.doctor_id
    JOIN dbo.employees emp ON emp.employee_id=d.employee_id JOIN dbo.services svc ON svc.service_id=a.service_id
    JOIN dbo.rooms r ON r.room_id=sl.room_id
    WHERE a.branch_id=@branch_id AND sl.service_date_local=@business_date AND a.status='CONFIRMED'
      AND NOT EXISTS(SELECT 1 FROM dbo.encounters e WHERE e.appointment_id=a.appointment_id AND e.status<>'CANCELLED')
    ORDER BY a.scheduled_start_utc,a.appointment_id;

    SELECT CONVERT(varchar(36),d.public_id) AS publicId,emp.full_name AS fullName
    FROM dbo.doctors d JOIN dbo.employees emp ON emp.employee_id=d.employee_id
    WHERE d.is_active=1 AND emp.is_active=1 AND emp.employment_status='ACTIVE'
      AND (d.license_issued_date IS NULL OR d.license_issued_date<=@business_date)
      AND (d.license_expiry_date IS NULL OR d.license_expiry_date>=@business_date)
      AND EXISTS(SELECT 1 FROM dbo.doctor_branch_assignments a WHERE a.doctor_id=d.doctor_id
          AND a.branch_id=@branch_id AND a.is_active=1 AND a.effective_from<=@business_date
          AND (a.effective_to IS NULL OR a.effective_to>=@business_date))
    ORDER BY emp.full_name;

    SELECT CONVERT(varchar(36),public_id) AS publicId,room_code AS code,room_name AS name
    FROM dbo.rooms WHERE branch_id=@branch_id AND is_active=1 ORDER BY room_name;

    SELECT CONVERT(varchar(36),svc.public_id) AS publicId,svc.service_code AS code,svc.service_name AS name,
           CONVERT(varchar(30),bp.price_amount) AS priceAmount,bp.currency_code AS currencyCode
    FROM dbo.services svc CROSS APPLY(SELECT TOP(1) p.price_amount,p.currency_code
        FROM dbo.service_branch_prices p WHERE p.branch_id=@branch_id AND p.service_id=svc.service_id
          AND p.is_available=1 AND p.effective_from<=@business_date
          AND (p.effective_to IS NULL OR p.effective_to>=@business_date) ORDER BY p.effective_from DESC) bp
    WHERE svc.is_active=1 ORDER BY svc.service_name;

    SELECT CONVERT(varchar(36),d.public_id) AS doctorPublicId,CONVERT(varchar(36),svc.public_id) AS servicePublicId
    FROM dbo.doctor_services ds JOIN dbo.doctors d ON d.doctor_id=ds.doctor_id
    JOIN dbo.services svc ON svc.service_id=ds.service_id
    WHERE ds.is_active=1 AND d.is_active=1 AND svc.is_active=1
      AND EXISTS(SELECT 1 FROM dbo.doctor_branch_assignments a WHERE a.doctor_id=d.doctor_id
          AND a.branch_id=@branch_id AND a.is_active=1 AND a.effective_from<=@business_date
          AND (a.effective_to IS NULL OR a.effective_to>=@business_date));

    SELECT CONVERT(varchar(36),d.public_id) AS doctorPublicId,
           CONVERT(varchar(36),r.public_id) AS roomPublicId,
           CONVERT(varchar(36),svc.public_id) AS servicePublicId,
           s.starts_at_utc AS startsAtUtc,
           CONVERT(char(5),s.start_time_local,108) AS startTimeLocal
    FROM dbo.appointment_slots s
    JOIN dbo.branches b ON b.branch_id=s.branch_id AND b.is_active=1
    JOIN dbo.doctors d ON d.doctor_id=s.doctor_id AND d.is_active=1
      AND (d.license_issued_date IS NULL OR d.license_issued_date<=@business_date)
      AND (d.license_expiry_date IS NULL OR d.license_expiry_date>=@business_date)
    JOIN dbo.employees emp ON emp.employee_id=d.employee_id AND emp.is_active=1 AND emp.employment_status='ACTIVE'
    JOIN dbo.doctor_branch_assignments dba ON dba.doctor_id=d.doctor_id AND dba.branch_id=@branch_id
      AND dba.is_active=1 AND dba.effective_from<=@business_date
      AND (dba.effective_to IS NULL OR dba.effective_to>=@business_date)
    JOIN dbo.rooms r ON r.room_id=s.room_id AND r.is_active=1
    JOIN dbo.doctor_services ds ON ds.doctor_id=d.doctor_id AND ds.is_active=1
    JOIN dbo.services svc ON svc.service_id=ds.service_id AND svc.is_active=1
    WHERE s.branch_id=@branch_id AND s.service_date_local=@business_date AND s.status='OPEN'
      AND (svc.service_type NOT IN ('CONSULTATION','LAB','IMAGING','PROCEDURE','VACCINATION')
           OR r.room_type = CASE WHEN svc.service_type='VACCINATION' THEN 'PROCEDURE' ELSE svc.service_type END)
      AND s.walk_in_encounter_id IS NULL AND s.starts_at_utc>=SYSUTCDATETIME()
      AND s.starts_at_utc<=DATEADD(MINUTE,b.walk_in_max_wait_minutes,SYSUTCDATETIME())
      AND COALESCE(ds.custom_duration_min,svc.default_duration_min)<=DATEDIFF(MINUTE,s.starts_at_utc,s.ends_at_utc)
      AND EXISTS(SELECT 1 FROM dbo.service_branch_prices bp WHERE bp.branch_id=@branch_id
          AND bp.service_id=svc.service_id AND bp.is_available=1 AND bp.effective_from<=@business_date
          AND (bp.effective_to IS NULL OR bp.effective_to>=@business_date))
      AND NOT EXISTS(SELECT 1 FROM dbo.appointments a WHERE a.slot_id=s.slot_id AND a.occupies_slot=1)
    ORDER BY s.starts_at_utc,d.public_id,r.public_id,svc.public_id;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_search_reception_patients
    @actor_user_id bigint,
    @branch_public_id uniqueidentifier,
    @query nvarchar(100)
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @branch_id bigint=(SELECT branch_id FROM dbo.branches WHERE public_id=@branch_public_id AND is_active=1);
    IF @branch_id IS NULL THROW 53750,N'Chi nhánh không tồn tại hoặc đã ngừng hoạt động.',1;
    EXEC dbo.sp_assert_permission @actor_user_id,'ENCOUNTERS_CREATE',@branch_id;
    IF LEN(LTRIM(RTRIM(COALESCE(@query,N''))))<2 THROW 53751,N'Từ khóa tìm bệnh nhân phải có ít nhất 2 ký tự.',1;
    SELECT TOP(30) CONVERT(varchar(36),public_id) AS publicId,patient_code AS code,full_name AS fullName,
           date_of_birth AS dateOfBirth,gender,phone
    FROM dbo.patients
    WHERE registration_branch_id=@branch_id AND status='ACTIVE'
      AND (patient_code LIKE '%'+CONVERT(varchar(100),@query)+'%' OR full_name LIKE N'%'+@query+N'%'
           OR phone_normalized LIKE '%'+REPLACE(REPLACE(REPLACE(CONVERT(varchar(100),@query),' ',''),'-',''),'.','')+'%'
           OR national_id_normalized=REPLACE(REPLACE(CONVERT(varchar(30),@query),' ',''),'-',''))
    ORDER BY full_name,patient_id;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_check_in_appointment
    @actor_user_id bigint,
    @appointment_public_id uniqueidentifier,
    @priority_level tinyint=0,
    @idempotency_key uniqueidentifier,
    @encounter_public_id uniqueidentifier OUTPUT,
    @queue_ticket_public_id uniqueidentifier OUTPUT,
    @display_number varchar(20) OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @appointment_id bigint=(SELECT appointment_id FROM dbo.appointments WHERE public_id=@appointment_public_id),
            @encounter_id bigint,@queue_ticket_id bigint;
    IF @appointment_id IS NULL THROW 53752,N'Lịch hẹn không tồn tại.',1;
    EXEC dbo.sp_check_in_appointment @actor_user_id=@actor_user_id,@appointment_id=@appointment_id,
        @priority_level=@priority_level,@idempotency_key=@idempotency_key,@encounter_id=@encounter_id OUTPUT,
        @queue_ticket_id=@queue_ticket_id OUTPUT,@display_number=@display_number OUTPUT;
    SELECT @encounter_public_id=public_id FROM dbo.encounters WHERE encounter_id=@encounter_id;
    SELECT @queue_ticket_public_id=public_id FROM dbo.queue_tickets WHERE queue_ticket_id=@queue_ticket_id;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_create_walk_in_encounter
    @actor_user_id bigint,
    @branch_public_id uniqueidentifier,
    @patient_public_id uniqueidentifier,
    @doctor_public_id uniqueidentifier,
    @room_public_id uniqueidentifier,
    @service_public_id uniqueidentifier,
    @chief_complaint nvarchar(1000)=NULL,
    @priority_level tinyint=0,
    @idempotency_key uniqueidentifier,
    @encounter_public_id uniqueidentifier OUTPUT,
    @queue_ticket_public_id uniqueidentifier OUTPUT,
    @display_number varchar(20) OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @branch_id bigint=(SELECT branch_id FROM dbo.branches WHERE public_id=@branch_public_id AND is_active=1),
            @patient_id bigint=(SELECT patient_id FROM dbo.patients WHERE public_id=@patient_public_id),
            @doctor_id bigint=(SELECT doctor_id FROM dbo.doctors WHERE public_id=@doctor_public_id),
            @room_id bigint=(SELECT room_id FROM dbo.rooms WHERE public_id=@room_public_id),
            @service_id bigint=(SELECT service_id FROM dbo.services WHERE public_id=@service_public_id),
            @encounter_id bigint,@queue_ticket_id bigint;
    IF @branch_id IS NULL OR @patient_id IS NULL OR @doctor_id IS NULL OR @room_id IS NULL OR @service_id IS NULL
        THROW 53753,N'Chi nhánh, bệnh nhân, bác sĩ, phòng hoặc dịch vụ không tồn tại.',1;
    EXEC dbo.sp_create_walk_in_encounter @actor_user_id=@actor_user_id,@branch_id=@branch_id,
        @patient_id=@patient_id,@doctor_id=@doctor_id,@room_id=@room_id,@service_id=@service_id,
        @chief_complaint=@chief_complaint,@priority_level=@priority_level,@idempotency_key=@idempotency_key,
        @encounter_id=@encounter_id OUTPUT,@queue_ticket_id=@queue_ticket_id OUTPUT,@display_number=@display_number OUTPUT;
    SELECT @encounter_public_id=public_id FROM dbo.encounters WHERE encounter_id=@encounter_id;
    SELECT @queue_ticket_public_id=public_id FROM dbo.queue_tickets WHERE queue_ticket_id=@queue_ticket_id;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_call_next_queue_ticket
    @actor_user_id bigint,
    @branch_public_id uniqueidentifier,
    @queue_type varchar(20)='GENERAL',
    @queue_ticket_public_id uniqueidentifier OUTPUT,
    @encounter_public_id uniqueidentifier OUTPUT,
    @display_number varchar(20) OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @branch_id bigint=(SELECT branch_id FROM dbo.branches WHERE public_id=@branch_public_id AND is_active=1),
            @queue_ticket_id bigint,@encounter_id bigint;
    IF @branch_id IS NULL THROW 53750,N'Chi nhánh không tồn tại.',1;
    EXEC dbo.sp_call_next_queue_ticket @actor_user_id=@actor_user_id,@branch_id=@branch_id,@queue_type=@queue_type,
        @queue_ticket_id=@queue_ticket_id OUTPUT,@encounter_id=@encounter_id OUTPUT,@display_number=@display_number OUTPUT;
    SELECT @queue_ticket_public_id=public_id FROM dbo.queue_tickets WHERE queue_ticket_id=@queue_ticket_id;
    SELECT @encounter_public_id=public_id FROM dbo.encounters WHERE encounter_id=@encounter_id;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_change_queue_ticket_status
    @actor_user_id bigint,
    @queue_ticket_public_id uniqueidentifier,
    @action varchar(10),
    @reason nvarchar(500)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF @action IS NULL OR @action NOT IN ('SKIP','RECALL') OR LEN(TRIM(COALESCE(@reason,N'')))<10
       OR LEN(@reason)>500
        THROW 53760,N'Hành động hoặc lý do điều phối số không hợp lệ.',1;
    DECLARE @branch_id bigint,@encounter_id bigint;
    SELECT @branch_id=e.branch_id,@encounter_id=e.encounter_id
    FROM dbo.queue_tickets qt JOIN dbo.encounters e ON e.encounter_id=qt.encounter_id
    WHERE qt.public_id=@queue_ticket_public_id;
    IF @encounter_id IS NULL THROW 53761,N'Không tìm thấy số hàng đợi.',1;
    EXEC dbo.sp_assert_permission @actor_user_id,'QUEUE_MANAGE',@branch_id;
    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @encounter_status varchar(20),@ticket_status varchar(20),@ticket_id bigint,
                @display_number varchar(20),@session_status varchar(20),@session_date date,
                @business_date date,@encounter_public_id uniqueidentifier;
        SELECT @encounter_status=status,@encounter_public_id=public_id
        FROM dbo.encounters WITH (UPDLOCK,HOLDLOCK) WHERE encounter_id=@encounter_id;
        SELECT @ticket_id=qt.queue_ticket_id,@ticket_status=qt.status,
               @display_number=qt.display_number,@session_status=qs.status,
               @session_date=qs.queue_date_local
        FROM dbo.queue_tickets qt WITH (UPDLOCK,HOLDLOCK)
        JOIN dbo.queue_sessions qs ON qs.queue_session_id=qt.queue_session_id
        WHERE qt.public_id=@queue_ticket_public_id AND qt.encounter_id=@encounter_id;
        EXEC dbo.sp_get_branch_business_date @branch_id,NULL,@business_date OUTPUT;
        IF @encounter_status<>'WAITING' OR @session_status<>'OPEN' OR @session_date<>@business_date
           OR (@action='SKIP' AND @ticket_status<>'CALLED')
           OR (@action='RECALL' AND @ticket_status<>'SKIPPED')
            THROW 53762,N'Số hoặc lượt khám đã đổi trạng thái; tải lại hàng đợi.',1;
        IF @action='SKIP'
            UPDATE dbo.queue_tickets SET status='SKIPPED',notes=TRIM(@reason)
            WHERE queue_ticket_id=@ticket_id AND status='CALLED';
        ELSE
            UPDATE dbo.queue_tickets SET status='CALLED',called_at_utc=SYSUTCDATETIME(),
                called_by_user_id=@actor_user_id,notes=TRIM(@reason)
            WHERE queue_ticket_id=@ticket_id AND status='SKIPPED';
        IF @@ROWCOUNT<>1 THROW 53762,N'Số đã đổi trạng thái; tải lại hàng đợi.',1;
        DECLARE @new_status varchar(20)=CASE WHEN @action='SKIP' THEN 'SKIPPED' ELSE 'CALLED' END;
        DECLARE @event_type varchar(50)=CASE WHEN @action='SKIP' THEN 'QUEUE_TICKET_SKIPPED'
            ELSE 'QUEUE_TICKET_RECALLED' END;
        INSERT dbo.outbox_events(aggregate_type,aggregate_id,event_type,payload_json)
        VALUES('QUEUE_TICKET',CONVERT(varchar(36),@queue_ticket_public_id),@event_type,
            CONCAT(N'{"queueTicketPublicId":"',CONVERT(varchar(36),@queue_ticket_public_id),
                N'","encounterPublicId":"',CONVERT(varchar(36),@encounter_public_id),
                N'","displayNumber":"',STRING_ESCAPE(@display_number,'json'),N'"}'));
        DECLARE @entity_id varchar(100)=CONVERT(varchar(36),@queue_ticket_public_id);
        DECLARE @audit_json nvarchar(max)=CONCAT(N'{"from":"',@ticket_status,N'","to":"',
            @new_status,N'","reason":"',STRING_ESCAPE(TRIM(@reason),'json'),N'"}');
        EXEC dbo.sp_write_audit @actor_user_id,@branch_id,@event_type,'QUEUE_TICKET',
            @entity_id=@entity_id,@new_values_json=@audit_json;
        COMMIT TRANSACTION;
        SELECT CONVERT(varchar(36),@queue_ticket_public_id) AS queueTicketPublicId,
            CONVERT(varchar(36),@encounter_public_id) AS encounterPublicId,
            @display_number AS displayNumber,@new_status AS status;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_doctor_queue_action
    @actor_user_id bigint,
    @encounter_public_id uniqueidentifier,
    @action varchar(10),
    @reason nvarchar(500)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF @action IS NULL OR @action NOT IN ('SKIP','RECALL')
       OR LEN(TRIM(COALESCE(@reason,N'')))<10 OR LEN(@reason)>500
        THROW 53760,N'Hành động hoặc lý do điều phối số không hợp lệ.',1;

    DECLARE @encounter_id bigint,@branch_id bigint,@doctor_id bigint,@actor_doctor_id bigint;
    SELECT @encounter_id=e.encounter_id,@branch_id=e.branch_id,@doctor_id=e.attending_doctor_id
    FROM dbo.encounters e WHERE e.public_id=@encounter_public_id;
    IF @encounter_id IS NULL THROW 53802,N'Lượt khám không tồn tại.',1;
    EXEC dbo.sp_assert_permission @actor_user_id,'ENCOUNTERS_CLINICAL',@branch_id;
    SELECT @actor_doctor_id=d.doctor_id FROM dbo.doctors d
    JOIN dbo.employees emp ON emp.employee_id=d.employee_id
    WHERE emp.user_id=@actor_user_id AND emp.is_active=1
      AND emp.employment_status='ACTIVE' AND d.is_active=1;
    IF @actor_doctor_id IS NULL OR @actor_doctor_id<>@doctor_id
        THROW 53261,N'Chỉ bác sĩ phụ trách được điều phối số này.',1;

    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @encounter_status varchar(20),@ticket_status varchar(20),@ticket_id bigint,
                @ticket_public_id uniqueidentifier,@display_number varchar(20),
                @session_status varchar(20),@session_date date,@business_date date;
        SELECT @encounter_status=e.status,@doctor_id=e.attending_doctor_id
        FROM dbo.encounters e WITH (UPDLOCK,HOLDLOCK)
        WHERE e.encounter_id=@encounter_id;
        IF @doctor_id<>@actor_doctor_id
            THROW 53261,N'Lượt khám đã đổi bác sĩ phụ trách.',1;
        SELECT @ticket_id=qt.queue_ticket_id,@ticket_public_id=qt.public_id,
               @ticket_status=qt.status,@display_number=qt.display_number,
               @session_status=qs.status,@session_date=qs.queue_date_local
        FROM dbo.queue_tickets qt WITH (UPDLOCK,HOLDLOCK)
        JOIN dbo.queue_sessions qs ON qs.queue_session_id=qt.queue_session_id
        WHERE qt.encounter_id=@encounter_id AND qs.queue_type='GENERAL';
        EXEC dbo.sp_get_branch_business_date @branch_id,NULL,@business_date OUTPUT;
        IF @ticket_id IS NULL OR @encounter_status<>'WAITING' OR @session_status<>'OPEN'
           OR @session_date<>@business_date
           OR (@action='SKIP' AND @ticket_status<>'CALLED')
           OR (@action='RECALL' AND @ticket_status<>'SKIPPED')
            THROW 53762,N'Số hoặc lượt khám đã đổi trạng thái; tải lại hàng chờ.',1;
        IF @action='RECALL' AND EXISTS (
            SELECT 1 FROM dbo.queue_tickets other_ticket
            JOIN dbo.encounters other_encounter ON other_encounter.encounter_id=other_ticket.encounter_id
            JOIN dbo.queue_sessions other_session ON other_session.queue_session_id=other_ticket.queue_session_id
            WHERE other_encounter.attending_doctor_id=@doctor_id AND other_ticket.status='CALLED'
              AND other_ticket.queue_ticket_id<>@ticket_id
              AND other_session.branch_id=@branch_id AND other_session.queue_date_local=@business_date)
            THROW 53762,N'Bác sĩ còn số đã gọi chưa xử lý.',1;

        IF @action='SKIP'
            UPDATE dbo.queue_tickets SET status='SKIPPED',notes=TRIM(@reason)
            WHERE queue_ticket_id=@ticket_id AND status='CALLED';
        ELSE
            UPDATE dbo.queue_tickets SET status='CALLED',called_at_utc=SYSUTCDATETIME(),
                called_by_user_id=@actor_user_id,notes=TRIM(@reason)
            WHERE queue_ticket_id=@ticket_id AND status='SKIPPED';
        IF @@ROWCOUNT<>1 THROW 53762,N'Số đã đổi trạng thái; tải lại hàng chờ.',1;

        DECLARE @new_status varchar(20)=CASE WHEN @action='SKIP' THEN 'SKIPPED' ELSE 'CALLED' END;
        DECLARE @event_type varchar(50)=CASE WHEN @action='SKIP' THEN 'QUEUE_TICKET_SKIPPED'
            ELSE 'QUEUE_TICKET_RECALLED' END;
        INSERT dbo.outbox_events(aggregate_type,aggregate_id,event_type,payload_json)
        VALUES('QUEUE_TICKET',CONVERT(varchar(36),@ticket_public_id),@event_type,
            CONCAT(N'{"queueTicketPublicId":"',CONVERT(varchar(36),@ticket_public_id),
                N'","encounterPublicId":"',CONVERT(varchar(36),@encounter_public_id),
                N'","displayNumber":"',STRING_ESCAPE(@display_number,'json'),N'"}'));
        DECLARE @entity_id varchar(100)=CONVERT(varchar(36),@ticket_public_id);
        DECLARE @audit_json nvarchar(max)=CONCAT(N'{"from":"',@ticket_status,N'","to":"',
            @new_status,N'","reason":"',STRING_ESCAPE(TRIM(@reason),'json'),N'"}');
        EXEC dbo.sp_write_audit @actor_user_id,@branch_id,@event_type,'QUEUE_TICKET',
            @entity_id=@entity_id,@new_values_json=@audit_json;
        COMMIT TRANSACTION;
        SELECT CONVERT(varchar(36),@ticket_public_id) AS queueTicketPublicId,
            CONVERT(varchar(36),@encounter_public_id) AS encounterPublicId,
            @display_number AS displayNumber,@new_status AS status;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_preview_doctor_next_queue_ticket
    @actor_user_id bigint,
    @branch_public_id uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @branch_id bigint=(SELECT branch_id FROM dbo.branches WHERE public_id=@branch_public_id AND is_active=1),
            @doctor_id bigint;
    IF @branch_id IS NULL THROW 53801,N'Chi nhánh không tồn tại.',1;
    EXEC dbo.sp_assert_permission @actor_user_id,'ENCOUNTERS_CLINICAL',@branch_id;
    SELECT @doctor_id=d.doctor_id FROM dbo.doctors d
    JOIN dbo.employees emp ON emp.employee_id=d.employee_id
    WHERE emp.user_id=@actor_user_id AND emp.is_active=1
      AND emp.employment_status='ACTIVE' AND d.is_active=1;
    IF @doctor_id IS NULL THROW 53260,N'Chỉ bác sĩ được xem số khám kế tiếp.',1;

    DECLARE @business_date date;
    EXEC dbo.sp_get_branch_business_date @branch_id,NULL,@business_date OUTPUT;
    SELECT TOP (1) CONVERT(varchar(36),e.public_id) AS encounterPublicId,
           qt.display_number AS displayNumber,p.full_name AS patientName,
           p.patient_code AS patientCode,r.room_name AS roomName
    FROM dbo.queue_tickets qt
    JOIN dbo.queue_sessions qs ON qs.queue_session_id=qt.queue_session_id
    JOIN dbo.encounters e ON e.encounter_id=qt.encounter_id AND e.status='WAITING'
    JOIN dbo.patients p ON p.patient_id=e.patient_id
    LEFT JOIN dbo.rooms r ON r.room_id=e.room_id
    LEFT JOIN dbo.appointments a ON a.appointment_id=e.appointment_id
    LEFT JOIN dbo.appointment_slots ws ON ws.walk_in_encounter_id=e.encounter_id
    WHERE qs.branch_id=@branch_id AND qs.queue_date_local=@business_date
      AND qs.queue_type='GENERAL' AND qs.status='OPEN' AND qt.status='WAITING'
      AND e.attending_doctor_id=@doctor_id AND e.arrived_at_utc IS NOT NULL
      AND NOT EXISTS (
          SELECT 1 FROM dbo.queue_tickets busy
          JOIN dbo.encounters active_encounter ON active_encounter.encounter_id=busy.encounter_id
          JOIN dbo.queue_sessions busy_session ON busy_session.queue_session_id=busy.queue_session_id
          WHERE active_encounter.attending_doctor_id=@doctor_id
            AND busy.queue_ticket_id<>qt.queue_ticket_id AND busy.status='CALLED'
            AND busy_session.queue_date_local=@business_date AND busy_session.branch_id=@branch_id)
    ORDER BY qt.priority_level DESC,
             CASE WHEN a.appointment_id IS NOT NULL THEN 0 ELSE 1 END,
             COALESCE(a.scheduled_start_utc,ws.starts_at_utc,qt.issued_at_utc),
             qt.issued_at_utc,qt.queue_number;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_change_queue_session_status
    @actor_user_id bigint,
    @branch_public_id uniqueidentifier,
    @action varchar(10),
    @reason nvarchar(500)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF @action IS NULL OR @action NOT IN ('CLOSE','REOPEN')
       OR LEN(TRIM(COALESCE(@reason,N'')))<10 OR LEN(@reason)>500
        THROW 53773,N'Hành động hoặc lý do kết ca không hợp lệ.',1;
    DECLARE @branch_id bigint=(SELECT branch_id FROM dbo.branches WHERE public_id=@branch_public_id AND is_active=1);
    IF @branch_id IS NULL THROW 53750,N'Chi nhánh không tồn tại hoặc đã ngừng hoạt động.',1;
    EXEC dbo.sp_assert_permission @actor_user_id,'QUEUE_SESSION_MANAGE',@branch_id;

    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @business_date date,@session_id bigint,@current_status varchar(20),@changed bit=0;
        EXEC dbo.sp_get_branch_business_date @branch_id,NULL,@business_date OUTPUT;
        DECLARE @lock_result int,@resource nvarchar(255)=CONCAT(N'queue:',@branch_id,N':',
            CONVERT(char(8),@business_date,112),N':GENERAL');
        EXEC @lock_result=sys.sp_getapplock @Resource=@resource,@LockMode='Exclusive',
            @LockOwner='Transaction',@LockTimeout=10000;
        IF @lock_result<0 THROW 53772,N'Không thể khóa phiên hàng đợi; hãy thử lại.',1;

        SELECT @session_id=queue_session_id,@current_status=status
        FROM dbo.queue_sessions WITH (UPDLOCK,HOLDLOCK)
        WHERE branch_id=@branch_id AND queue_date_local=@business_date AND queue_type='GENERAL';

        IF @action='CLOSE' AND COALESCE(@current_status,'NONE')<>'CLOSED'
        BEGIN
            IF EXISTS (SELECT 1 FROM dbo.queue_tickets qt WITH (UPDLOCK,HOLDLOCK)
                JOIN dbo.queue_sessions qs ON qs.queue_session_id=qt.queue_session_id
                WHERE qs.branch_id=@branch_id AND qs.queue_date_local=@business_date AND qs.queue_type='GENERAL'
                  AND qt.status IN ('WAITING','CALLED','SERVING','SKIPPED'))
               OR EXISTS (SELECT 1 FROM dbo.reception_arrivals ra WITH (UPDLOCK,HOLDLOCK)
                JOIN dbo.queue_sessions qs ON qs.queue_session_id=ra.queue_session_id
                WHERE qs.branch_id=@branch_id AND qs.queue_date_local=@business_date
                  AND ra.status IN ('WAITING','CALLED'))
               OR EXISTS (SELECT 1 FROM dbo.appointments a WITH (UPDLOCK,HOLDLOCK)
                JOIN dbo.appointment_slots s ON s.slot_id=a.slot_id
                WHERE a.branch_id=@branch_id AND s.service_date_local=@business_date
                  AND a.status IN ('PENDING','CONFIRMED','CHECKED_IN','IN_PROGRESS'))
                THROW 53771,N'Còn số hoặc lịch hẹn đang hoạt động; chưa thể kết ca.',1;
            IF @session_id IS NULL
            BEGIN
                INSERT dbo.queue_sessions(branch_id,queue_date_local,queue_type,status,closed_at_utc)
                VALUES(@branch_id,@business_date,'GENERAL','CLOSED',SYSUTCDATETIME());
                SET @session_id=SCOPE_IDENTITY();
            END
            ELSE
                UPDATE dbo.queue_sessions SET status='CLOSED',closed_at_utc=SYSUTCDATETIME()
                WHERE queue_session_id=@session_id AND status='OPEN';
            SET @changed=1;
        END
        ELSE IF @action='REOPEN'
        BEGIN
            IF @session_id IS NULL THROW 53772,N'Chưa có phiên hàng đợi để mở lại.',1;
            IF @current_status='CLOSED'
            BEGIN
                UPDATE dbo.queue_sessions SET status='OPEN',closed_at_utc=NULL
                WHERE queue_session_id=@session_id AND status='CLOSED';
                SET @changed=1;
            END;
        END;

        IF @changed=1
        BEGIN
            DECLARE @session_public_id uniqueidentifier=(SELECT public_id FROM dbo.queue_sessions WHERE queue_session_id=@session_id);
            DECLARE @session_entity_id varchar(100)=CONVERT(varchar(36),@session_public_id);
            DECLARE @new_status varchar(20)=CASE WHEN @action='CLOSE' THEN 'CLOSED' ELSE 'OPEN' END;
            DECLARE @event_type varchar(50)=CASE WHEN @action='CLOSE' THEN 'QUEUE_SESSION_CLOSED' ELSE 'QUEUE_SESSION_REOPENED' END;
            DECLARE @audit_json nvarchar(max)=CONCAT(N'{"from":"',COALESCE(@current_status,'NONE'),N'","to":"',
                @new_status,N'","reason":"',STRING_ESCAPE(TRIM(@reason),'json'),N'"}');
            EXEC dbo.sp_write_audit @actor_user_id,@branch_id,@event_type,'QUEUE_SESSION',
                 @entity_id=@session_entity_id,@new_values_json=@audit_json;
            INSERT dbo.outbox_events(aggregate_type,aggregate_id,event_type,payload_json)
            VALUES('QUEUE_SESSION',@session_entity_id,@event_type,
                CONCAT(N'{"queueSessionPublicId":"',@session_entity_id,
                       N'","branchPublicId":"',CONVERT(varchar(36),@branch_public_id),
                       N'","status":"',@new_status,N'"}'));
        END;
        COMMIT TRANSACTION;

        SELECT CONVERT(varchar(36),public_id) AS publicId,queue_date_local AS businessDate,
            status,last_number AS lastNumber
        FROM dbo.queue_sessions WHERE queue_session_id=@session_id;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_update_encounter_clinical_notes
    @actor_user_id bigint,
    @encounter_id bigint,
    @expected_row_ver binary(8),
    @history_of_present_illness nvarchar(max)=NULL,
    @physical_examination nvarchar(max)=NULL,
    @clinical_assessment nvarchar(max)=NULL,
    @treatment_plan nvarchar(max)=NULL,
    @follow_up_instructions nvarchar(max)=NULL,
    @follow_up_date date=NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @branch_id bigint,@doctor_user_id bigint;
    SELECT @branch_id=e.branch_id,@doctor_user_id=emp.user_id
    FROM dbo.encounters e JOIN dbo.doctors d ON d.doctor_id=e.attending_doctor_id
    JOIN dbo.employees emp ON emp.employee_id=d.employee_id WHERE e.encounter_id=@encounter_id;
    EXEC dbo.sp_assert_permission @actor_user_id,'ENCOUNTERS_CLINICAL',@branch_id;
    IF @doctor_user_id IS NULL OR @doctor_user_id<>@actor_user_id
        THROW 53222,N'Chỉ bác sĩ phụ trách được ghi nội dung khám.',1;

    BEGIN TRY
        BEGIN TRANSACTION;
        UPDATE dbo.encounters WITH (UPDLOCK,HOLDLOCK)
           SET history_of_present_illness=@history_of_present_illness,
               physical_examination=@physical_examination,
               clinical_assessment=@clinical_assessment,treatment_plan=@treatment_plan,
               follow_up_instructions=@follow_up_instructions,follow_up_date=@follow_up_date,
               updated_at_utc=SYSUTCDATETIME()
         WHERE encounter_id=@encounter_id AND status='IN_PROGRESS' AND row_ver=@expected_row_ver;
        IF @@ROWCOUNT=0
        BEGIN
            IF NOT EXISTS (SELECT 1 FROM dbo.encounters WHERE encounter_id=@encounter_id AND status='IN_PROGRESS')
                THROW 53223,N'Lượt khám không ở trạng thái IN_PROGRESS.',1;
            THROW 53930,N'Nội dung khám đã được cập nhật ở phiên khác.',1;
        END;
        DECLARE @entity_id varchar(100);
        SELECT @entity_id=CONVERT(varchar(36),public_id) FROM dbo.encounters WHERE encounter_id=@encounter_id;
        EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'ENCOUNTER_CLINICAL_UPDATED','ENCOUNTER',@entity_id;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_add_vital_signs
    @actor_user_id bigint,
    @encounter_id bigint,
    @temperature_c decimal(4,1)=NULL,
    @pulse_bpm smallint=NULL,
    @respiratory_rate_bpm smallint=NULL,
    @systolic_bp_mmhg smallint=NULL,
    @diastolic_bp_mmhg smallint=NULL,
    @spo2_percent decimal(5,2)=NULL,
    @height_cm decimal(6,2)=NULL,
    @weight_kg decimal(6,2)=NULL,
    @pain_score tinyint=NULL,
    @notes nvarchar(500)=NULL,
    @vital_sign_id bigint OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @branch_id bigint;
    SELECT @branch_id=branch_id FROM dbo.encounters WHERE encounter_id=@encounter_id;
    EXEC dbo.sp_assert_permission @actor_user_id,'ENCOUNTERS_CLINICAL',@branch_id;
    IF NOT EXISTS
    (
        SELECT 1 FROM dbo.employees emp
        LEFT JOIN dbo.doctors d ON d.employee_id=emp.employee_id
        JOIN dbo.encounters e ON e.encounter_id=@encounter_id
        WHERE emp.user_id=@actor_user_id AND emp.is_active=1 AND emp.employment_status='ACTIVE'
          AND ((emp.employee_type='NURSE' AND emp.primary_branch_id=@branch_id)
               OR (emp.employee_type='DOCTOR' AND d.doctor_id=e.attending_doctor_id))
    ) THROW 53224,N'Người dùng không phải nhân sự lâm sàng hợp lệ tại chi nhánh.',1;

    BEGIN TRY
        BEGIN TRANSACTION;
        IF NOT EXISTS (SELECT 1 FROM dbo.encounters WITH (UPDLOCK,HOLDLOCK)
                       WHERE encounter_id=@encounter_id AND status IN ('WAITING','IN_PROGRESS'))
            THROW 53225,N'Lượt khám không cho phép ghi sinh hiệu.',1;
        INSERT dbo.encounter_vital_signs
            (encounter_id,temperature_c,pulse_bpm,respiratory_rate_bpm,systolic_bp_mmhg,
             diastolic_bp_mmhg,spo2_percent,height_cm,weight_kg,pain_score,notes,measured_by_user_id)
        VALUES
            (@encounter_id,@temperature_c,@pulse_bpm,@respiratory_rate_bpm,@systolic_bp_mmhg,
             @diastolic_bp_mmhg,@spo2_percent,@height_cm,@weight_kg,@pain_score,@notes,@actor_user_id);
        SET @vital_sign_id=SCOPE_IDENTITY();
        DECLARE @entity_id varchar(100);
        SELECT @entity_id=CONVERT(varchar(36),public_id) FROM dbo.encounter_vital_signs WHERE vital_sign_id=@vital_sign_id;
        EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'VITAL_SIGNS_ADDED','VITAL_SIGN',@entity_id;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_add_encounter_diagnosis
    @actor_user_id bigint,
    @encounter_id bigint,
    @diagnosis_catalog_id bigint=NULL,
    @diagnosis_code varchar(30),
    @diagnosis_name nvarchar(500),
    @diagnosis_type varchar(20)='FINAL',
    @is_primary bit=0,
    @notes nvarchar(1000)=NULL,
    @encounter_diagnosis_id bigint OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @branch_id bigint,@doctor_user_id bigint;
    SELECT @branch_id=e.branch_id,@doctor_user_id=emp.user_id
    FROM dbo.encounters e JOIN dbo.doctors d ON d.doctor_id=e.attending_doctor_id
    JOIN dbo.employees emp ON emp.employee_id=d.employee_id WHERE e.encounter_id=@encounter_id;
    EXEC dbo.sp_assert_permission @actor_user_id,'ENCOUNTERS_CLINICAL',@branch_id;
    IF @doctor_user_id IS NULL OR @doctor_user_id<>@actor_user_id
        THROW 53226,N'Chỉ bác sĩ phụ trách được ghi chẩn đoán.',1;

    BEGIN TRY
        BEGIN TRANSACTION;
        IF NOT EXISTS (SELECT 1 FROM dbo.encounters WITH (UPDLOCK,HOLDLOCK)
                       WHERE encounter_id=@encounter_id AND status='IN_PROGRESS')
            THROW 53227,N'Lượt khám không ở trạng thái IN_PROGRESS.',1;
        IF @is_primary=1 AND EXISTS (SELECT 1 FROM dbo.encounter_diagnoses WITH (UPDLOCK,HOLDLOCK)
                                    WHERE encounter_id=@encounter_id AND is_primary=1)
            THROW 53228,N'Lượt khám đã có chẩn đoán chính.',1;
        IF @diagnosis_catalog_id IS NOT NULL
        BEGIN
            SELECT @diagnosis_code=diagnosis_code,@diagnosis_name=diagnosis_name
            FROM dbo.diagnosis_catalog WHERE diagnosis_catalog_id=@diagnosis_catalog_id AND is_active=1;
            IF @@ROWCOUNT=0 THROW 53229,N'Mã chẩn đoán danh mục không hợp lệ.',1;
        END;
        INSERT dbo.encounter_diagnoses
            (encounter_id,diagnosis_catalog_id,diagnosis_code_snapshot,diagnosis_name_snapshot,
             diagnosis_type,is_primary,notes,recorded_by_user_id)
        VALUES
            (@encounter_id,@diagnosis_catalog_id,@diagnosis_code,@diagnosis_name,
             @diagnosis_type,@is_primary,@notes,@actor_user_id);
        SET @encounter_diagnosis_id=SCOPE_IDENTITY();
        DECLARE @entity_id varchar(100);
        SELECT @entity_id=CONVERT(varchar(36),public_id) FROM dbo.encounter_diagnoses WHERE encounter_diagnosis_id=@encounter_diagnosis_id;
        EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'ENCOUNTER_DIAGNOSIS_ADDED',
             'ENCOUNTER_DIAGNOSIS',@entity_id;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_order_encounter_service
    @actor_user_id bigint,
    @encounter_id bigint,
    @service_id bigint,
    @quantity decimal(12,3)=1,
    @discount_amount decimal(19,2)=0,
    @notes nvarchar(1000)=NULL,
    @encounter_service_id bigint OUTPUT,
    @requires_prepayment bit=0
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @branch_id bigint,@doctor_user_id bigint;
    SELECT @branch_id=e.branch_id,@doctor_user_id=emp.user_id
    FROM dbo.encounters e JOIN dbo.doctors d ON d.doctor_id=e.attending_doctor_id
    JOIN dbo.employees emp ON emp.employee_id=d.employee_id WHERE e.encounter_id=@encounter_id;
    EXEC dbo.sp_assert_permission @actor_user_id,'ENCOUNTERS_CLINICAL',@branch_id;
    IF @doctor_user_id IS NULL OR @doctor_user_id<>@actor_user_id
        THROW 53230,N'Chỉ bác sĩ phụ trách được chỉ định dịch vụ.',1;
    IF @quantity<=0 THROW 53257,N'Số lượng dịch vụ phải lớn hơn 0.',1;

    BEGIN TRY
        BEGIN TRANSACTION;
        IF NOT EXISTS (SELECT 1 FROM dbo.encounters WITH (UPDLOCK,HOLDLOCK)
                       WHERE encounter_id=@encounter_id AND status='IN_PROGRESS')
            THROW 53231,N'Lượt khám không ở trạng thái IN_PROGRESS.',1;
        DECLARE @business_date date;
        EXEC dbo.sp_get_branch_business_date @branch_id,NULL,@business_date OUTPUT;
        INSERT dbo.encounter_services
            (encounter_id,service_id,service_code_snapshot,service_name_snapshot,
             service_type_snapshot,result_schema_snapshot_json,result_schema_snapshot_captured,
             requires_prepayment,quantity,unit_price_snapshot,discount_amount,
             status,ordered_by_user_id,notes)
        SELECT @encounter_id,s.service_id,s.service_code,s.service_name,s.service_type,
               s.result_schema_json,1,@requires_prepayment,@quantity,bp.price_amount,@discount_amount,
               'ORDERED',@actor_user_id,@notes
        FROM dbo.services s CROSS APPLY (SELECT TOP(1) p.price_amount
            FROM dbo.service_branch_prices p WHERE p.service_id=s.service_id AND p.branch_id=@branch_id
              AND p.is_available=1 AND p.effective_from<=@business_date
              AND (p.effective_to IS NULL OR p.effective_to>=@business_date)
            ORDER BY p.effective_from DESC) bp
        WHERE s.service_id=@service_id AND s.is_active=1;
        IF @@ROWCOUNT=0 THROW 53232,N'Dịch vụ không tồn tại hoặc đã ngừng.',1;
        SET @encounter_service_id=SCOPE_IDENTITY();
        DECLARE @entity_id varchar(100);
        SELECT @entity_id=CONVERT(varchar(36),public_id) FROM dbo.encounter_services WHERE encounter_service_id=@encounter_service_id;
        EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'ENCOUNTER_SERVICE_ORDERED',
             'ENCOUNTER_SERVICE',@entity_id;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_finalize_service_result
    @actor_user_id bigint,
    @encounter_service_id bigint,
    @summary nvarchar(max)=NULL,
    @conclusion nvarchar(max)=NULL,
    @result_json nvarchar(max)=NULL,
    @service_result_id bigint OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF @result_json IS NOT NULL AND ISJSON(@result_json)<>1
        THROW 53233,N'result_json không hợp lệ.',1;
    IF NULLIF(LTRIM(RTRIM(COALESCE(@summary,N''))),N'') IS NULL
       AND NULLIF(LTRIM(RTRIM(COALESCE(@conclusion,N''))),N'') IS NULL
       AND (@result_json IS NULL OR NOT EXISTS
       (
           SELECT 1 FROM OPENJSON(@result_json) value
           WHERE value.[type] IN (2,3)
              OR (value.[type]=1 AND NULLIF(LTRIM(RTRIM(value.value)),N'') IS NOT NULL)
              OR (value.[type] IN (4,5) AND EXISTS
                  (SELECT 1 FROM OPENJSON(value.value) nested
                   WHERE nested.[type] IN (2,3)
                      OR (nested.[type]=1 AND NULLIF(LTRIM(RTRIM(nested.value)),N'') IS NOT NULL)
                      OR nested.[type] IN (4,5)))
       ))
        THROW 53258,N'Kết quả FINAL không được để trống.',1;
    DECLARE @branch_id bigint,@doctor_user_id bigint,@service_type varchar(30);
    SELECT @branch_id=e.branch_id,@doctor_user_id=emp.user_id,@service_type=es.service_type_snapshot
    FROM dbo.encounter_services es JOIN dbo.encounters e ON e.encounter_id=es.encounter_id
    JOIN dbo.doctors d ON d.doctor_id=e.attending_doctor_id
    JOIN dbo.employees emp ON emp.employee_id=d.employee_id
    WHERE es.encounter_service_id=@encounter_service_id;
    EXEC dbo.sp_assert_permission @actor_user_id,'ENCOUNTERS_CLINICAL',@branch_id;
    IF (@doctor_user_id IS NULL OR @actor_user_id<>@doctor_user_id) AND NOT EXISTS (
        SELECT 1 FROM dbo.employees emp WHERE emp.user_id=@actor_user_id
          AND emp.employee_type IN ('LAB_TECH','TECHNICIAN')
          AND @service_type IN ('LAB','IMAGING','PROCEDURE')
          AND emp.primary_branch_id=@branch_id AND emp.is_active=1 AND emp.employment_status='ACTIVE')
        THROW 53259,N'Chỉ bác sĩ phụ trách hoặc kỹ thuật viên chi nhánh được chốt kết quả.',1;

    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @encounter_id bigint,@service_status varchar(20),@encounter_status varchar(20),
                @result_schema_json nvarchar(max);
        SELECT @encounter_id=es.encounter_id,@service_status=es.status,@encounter_status=e.status,
               @result_schema_json=es.result_schema_snapshot_json
        FROM dbo.encounter_services es WITH (UPDLOCK,HOLDLOCK)
        JOIN dbo.encounters e WITH (UPDLOCK,HOLDLOCK) ON e.encounter_id=es.encounter_id
        WHERE es.encounter_service_id=@encounter_service_id;
        IF @encounter_status<>'IN_PROGRESS' OR @service_status NOT IN ('ORDERED','IN_PROGRESS')
            THROW 53234,N'Lượt khám hoặc dịch vụ không cho phép chốt kết quả.',1;
        IF EXISTS (SELECT 1 FROM dbo.encounter_services es
                   WHERE es.encounter_service_id=@encounter_service_id AND es.requires_prepayment=1
                     AND es.line_amount>0
                     AND NOT EXISTS (SELECT 1 FROM dbo.encounter_service_prepayments esp
                         JOIN dbo.payments p ON p.payment_id=esp.payment_id AND p.status='SUCCEEDED'
                         WHERE esp.encounter_service_id=es.encounter_service_id))
            THROW 53271,N'Chỉ định cần được thu tiền tại quầy trước khi thực hiện.',1;
        IF EXISTS (SELECT 1 FROM dbo.service_results WHERE encounter_service_id=@encounter_service_id)
            THROW 53235,N'Dịch vụ đã có phiên bản kết quả.',1;
        EXEC dbo.sp_assert_service_result_schema @schema_json=@result_schema_json,
             @result_json=@result_json,@validate_result=1;

        INSERT dbo.service_results
            (encounter_service_id,result_version,status,summary,conclusion,result_json,
             entered_by_user_id,verified_by_user_id,verified_at_utc)
        VALUES
            (@encounter_service_id,1,'FINAL',@summary,@conclusion,@result_json,
             @actor_user_id,@actor_user_id,SYSUTCDATETIME());
        SET @service_result_id=SCOPE_IDENTITY();
        UPDATE dbo.encounter_services
           SET status='COMPLETED',performed_by_user_id=@actor_user_id,
               performed_at_utc=SYSUTCDATETIME()
         WHERE encounter_service_id=@encounter_service_id;
        DECLARE @entity_id varchar(100);
        SELECT @entity_id=CONVERT(varchar(36),public_id) FROM dbo.service_results WHERE service_result_id=@service_result_id;
        EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'SERVICE_RESULT_FINALIZED',
             'SERVICE_RESULT',@entity_id;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_complete_encounter
    @actor_user_id bigint,
    @encounter_id bigint
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @branch_id bigint,@doctor_user_id bigint;
    SELECT @branch_id=e.branch_id,@doctor_user_id=emp.user_id
    FROM dbo.encounters e JOIN dbo.doctors d ON d.doctor_id=e.attending_doctor_id
    JOIN dbo.employees emp ON emp.employee_id=d.employee_id WHERE e.encounter_id=@encounter_id;
    EXEC dbo.sp_assert_permission @actor_user_id,'ENCOUNTERS_CLINICAL',@branch_id;
    IF @doctor_user_id IS NULL OR @doctor_user_id<>@actor_user_id
        THROW 53236,N'Chỉ bác sĩ phụ trách được hoàn tất lượt khám.',1;

    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @status varchar(20),@appointment_id bigint;
        SELECT @status=status,@appointment_id=appointment_id
        FROM dbo.encounters WITH (UPDLOCK,HOLDLOCK) WHERE encounter_id=@encounter_id;
        IF @status='COMPLETED' BEGIN COMMIT TRANSACTION; RETURN; END;
        IF @status<>'IN_PROGRESS' THROW 53237,N'Lượt khám không ở trạng thái IN_PROGRESS.',1;
        IF NOT EXISTS (SELECT 1 FROM dbo.encounter_diagnoses WITH (UPDLOCK,HOLDLOCK)
                       WHERE encounter_id=@encounter_id AND is_primary=1)
            THROW 53238,N'Phải có một chẩn đoán chính trước khi hoàn tất.',1;

        UPDATE dbo.encounter_services
           SET status='COMPLETED',performed_by_user_id=@actor_user_id,performed_at_utc=SYSUTCDATETIME()
         WHERE encounter_id=@encounter_id AND service_type_snapshot='CONSULTATION'
           AND status IN ('ORDERED','IN_PROGRESS');
        IF EXISTS (SELECT 1 FROM dbo.encounter_services
                   WHERE encounter_id=@encounter_id AND status IN ('ORDERED','IN_PROGRESS'))
            THROW 53239,N'Còn dịch vụ chưa hoàn tất hoặc chưa hủy.',1;
        IF EXISTS (SELECT 1 FROM dbo.prescriptions
                   WHERE encounter_id=@encounter_id AND status='DRAFT')
            THROW 53240,N'Còn đơn thuốc DRAFT; hãy phát hành hoặc hủy trước khi hoàn tất.',1;

        UPDATE dbo.encounter_staff_assignments
           SET ended_at_utc=SYSUTCDATETIME()
         WHERE encounter_id=@encounter_id AND ended_at_utc IS NULL;
        UPDATE dbo.queue_tickets
           SET status='COMPLETED',completed_at_utc=SYSUTCDATETIME()
         WHERE encounter_id=@encounter_id AND status IN ('WAITING','CALLED','SERVING','SKIPPED');
        IF @appointment_id IS NOT NULL
            UPDATE dbo.appointments
               SET status='COMPLETED',occupies_slot=0,updated_at_utc=SYSUTCDATETIME()
             WHERE appointment_id=@appointment_id AND status='IN_PROGRESS';
        UPDATE dbo.encounters
           SET status='COMPLETED',is_in_progress=0,completed_at_utc=SYSUTCDATETIME(),
               updated_at_utc=SYSUTCDATETIME()
         WHERE encounter_id=@encounter_id;

        DECLARE @entity_id varchar(100);
        SELECT @entity_id=CONVERT(varchar(36),public_id) FROM dbo.encounters WHERE encounter_id=@encounter_id;
        EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'ENCOUNTER_COMPLETED','ENCOUNTER',@entity_id;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

/*
  Canonical signature manifests are versioned and computed in one place so the
  signing and verification paths cannot drift. V2 is retained only to verify
  records signed by an earlier baseline. V3 deliberately excludes mutable
  dispensing state (prescription.status and item.dispensed_quantity) while
  covering the immutable clinical prescription snapshot in full.
*/
CREATE OR ALTER PROCEDURE dbo.sp_compute_encounter_signature_hash
    @encounter_id bigint,
    @canonical_schema_version varchar(30),
    @payload_sha256 binary(32) OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    IF NOT EXISTS (SELECT 1 FROM dbo.encounters WHERE encounter_id=@encounter_id)
        THROW 53802,N'Lượt khám không tồn tại.',1;

    DECLARE @base_material nvarchar(max),@vital_material nvarchar(max),
            @diagnosis_material nvarchar(max),@service_material nvarchar(max),
            @result_material nvarchar(max),@rx_material nvarchar(max),
            @attachment_material nvarchar(max),@staff_material nvarchar(max),
            @canonical nvarchar(max);

    IF @canonical_schema_version='CLINIC_RECORD_V2'
    BEGIN
        SELECT @base_material=CONCAT(encounter_id,'|',encounter_code,'|',branch_id,'|',patient_id,'|',
                    attending_doctor_id,'|',CONVERT(varchar(33),arrived_at_utc,126),'|',
                    CONVERT(varchar(33),started_at_utc,126),'|',CONVERT(varchar(33),completed_at_utc,126),'|',
                    COALESCE(chief_complaint,N''),'|',COALESCE(history_of_present_illness,N''),'|',
                    COALESCE(physical_examination,N''),'|',COALESCE(clinical_assessment,N''),'|',
                    COALESCE(treatment_plan,N''),'|',COALESCE(follow_up_instructions,N''),'|',
                    COALESCE(CONVERT(char(10),follow_up_date,23),''))
        FROM dbo.encounters WHERE encounter_id=@encounter_id;
        SELECT @vital_material=STRING_AGG(CONVERT(nvarchar(max),CONCAT(
            vital_sign_id,':',CONVERT(varchar(33),measured_at_utc,126),':',
            COALESCE(CONVERT(varchar(30),temperature_c),''),':',COALESCE(CONVERT(varchar(30),pulse_bpm),''),':',
            COALESCE(CONVERT(varchar(30),respiratory_rate_bpm),''),':',COALESCE(CONVERT(varchar(30),systolic_bp_mmhg),''),':',
            COALESCE(CONVERT(varchar(30),diastolic_bp_mmhg),''),':',COALESCE(CONVERT(varchar(30),spo2_percent),''),':',
            COALESCE(CONVERT(varchar(30),height_cm),''),':',COALESCE(CONVERT(varchar(30),weight_kg),''),':',
            COALESCE(CONVERT(varchar(30),pain_score),''),':',COALESCE(notes,N''))),N'||')
            WITHIN GROUP (ORDER BY vital_sign_id)
        FROM dbo.encounter_vital_signs WHERE encounter_id=@encounter_id;
        SELECT @diagnosis_material=STRING_AGG(CONVERT(nvarchar(max),CONCAT(
            encounter_diagnosis_id,':',diagnosis_code_snapshot,':',diagnosis_name_snapshot,':',
            diagnosis_type,':',is_primary,':',COALESCE(notes,N''))),N'||')
            WITHIN GROUP (ORDER BY encounter_diagnosis_id)
        FROM dbo.encounter_diagnoses WHERE encounter_id=@encounter_id;
        SELECT @service_material=STRING_AGG(CONVERT(nvarchar(max),CONCAT(
            encounter_service_id,':',service_code_snapshot,':',service_name_snapshot,':',
            quantity,':',unit_price_snapshot,':',discount_amount,':',status)),N'||')
            WITHIN GROUP (ORDER BY encounter_service_id)
        FROM dbo.encounter_services WHERE encounter_id=@encounter_id;
        SELECT @result_material=STRING_AGG(CONVERT(nvarchar(max),CONCAT(
            sr.service_result_id,':',sr.encounter_service_id,':',sr.result_version,':',sr.status,':',
            COALESCE(sr.summary,N''),':',COALESCE(sr.conclusion,N''),':',COALESCE(sr.result_json,N''),':',
            COALESCE(CONVERT(varchar(30),rv.service_result_value_id),''),':',COALESCE(rv.item_code,''),':',
            COALESCE(rv.item_name,N''),':',COALESCE(rv.value_text,N''),':',
            COALESCE(CONVERT(varchar(60),rv.value_numeric),''),':',COALESCE(rv.unit,N''),':',
            COALESCE(rv.reference_range,N''),':',COALESCE(rv.abnormal_flag,''))),N'||')
            WITHIN GROUP (ORDER BY sr.service_result_id,rv.service_result_value_id)
        FROM dbo.service_results sr
        JOIN dbo.encounter_services es ON es.encounter_service_id=sr.encounter_service_id
        LEFT JOIN dbo.service_result_values rv ON rv.service_result_id=sr.service_result_id
        WHERE es.encounter_id=@encounter_id;
        SELECT @rx_material=STRING_AGG(CONVERT(nvarchar(max),CONCAT(
            p.prescription_id,':',p.prescription_code,':',p.status,':',pi.prescription_item_id,':',
            pi.medicine_id,':',pi.prescribed_quantity,':',pi.dose,':',pi.frequency,':',pi.usage_instruction)),N'||')
            WITHIN GROUP (ORDER BY p.prescription_id,pi.prescription_item_id)
        FROM dbo.prescriptions p JOIN dbo.prescription_items pi ON pi.prescription_id=p.prescription_id
        WHERE p.encounter_id=@encounter_id;
        SELECT @attachment_material=STRING_AGG(CONVERT(nvarchar(max),CONCAT(
            medical_attachment_id,':',storage_key,':',CONVERT(varchar(64),sha256_hash,2))),N'||')
            WITHIN GROUP (ORDER BY medical_attachment_id)
        FROM dbo.medical_attachments WHERE encounter_id=@encounter_id;
        SELECT @staff_material=STRING_AGG(CONVERT(nvarchar(max),CONCAT(
            encounter_staff_assignment_id,':',employee_id,':',assignment_role,':',
            CONVERT(varchar(33),assigned_at_utc,126),':',COALESCE(CONVERT(varchar(33),ended_at_utc,126),''))),N'||')
            WITHIN GROUP (ORDER BY encounter_staff_assignment_id)
        FROM dbo.encounter_staff_assignments WHERE encounter_id=@encounter_id;
        SET @canonical=CONCAT(N'CLINIC_RECORD_V2|',@base_material,
            N'|VT|',COALESCE(@vital_material,N''),N'|DX|',COALESCE(@diagnosis_material,N''),
            N'|SV|',COALESCE(@service_material,N''),N'|RS|',COALESCE(@result_material,N''),
            N'|RX|',COALESCE(@rx_material,N''),N'|AT|',COALESCE(@attachment_material,N''),
            N'|ST|',COALESCE(@staff_material,N''));
    END
    ELSE IF @canonical_schema_version='CLINIC_RECORD_V3'
    BEGIN
        SELECT @base_material=(SELECT
            CONVERT(varchar(36),e.public_id) AS encounterPublicId,e.encounter_code AS encounterCode,
            CONVERT(varchar(36),b.public_id) AS branchPublicId,
            CONVERT(varchar(36),p.public_id) AS patientPublicId,
            CONVERT(varchar(36),d.public_id) AS doctorPublicId,
            CONVERT(varchar(36),r.public_id) AS roomPublicId,e.encounter_source AS encounterSource,
            CONVERT(varchar(33),e.arrived_at_utc,126) AS arrivedAtUtc,
            CONVERT(varchar(33),e.started_at_utc,126) AS startedAtUtc,
            CONVERT(varchar(33),e.completed_at_utc,126) AS completedAtUtc,
            e.chief_complaint AS chiefComplaint,e.history_of_present_illness AS historyOfPresentIllness,
            e.physical_examination AS physicalExamination,e.clinical_assessment AS clinicalAssessment,
            e.treatment_plan AS treatmentPlan,e.follow_up_instructions AS followUpInstructions,
            CONVERT(char(10),e.follow_up_date,23) AS followUpDate
        FROM dbo.encounters e JOIN dbo.branches b ON b.branch_id=e.branch_id
        JOIN dbo.patients p ON p.patient_id=e.patient_id JOIN dbo.doctors d ON d.doctor_id=e.attending_doctor_id
        LEFT JOIN dbo.rooms r ON r.room_id=e.room_id WHERE e.encounter_id=@encounter_id
        FOR JSON PATH,INCLUDE_NULL_VALUES,WITHOUT_ARRAY_WRAPPER);
        SELECT @vital_material=(SELECT CONVERT(varchar(36),v.public_id) AS publicId,
            CONVERT(varchar(33),v.measured_at_utc,126) AS measuredAtUtc,
            CONVERT(varchar(30),v.temperature_c) AS temperatureC,CONVERT(varchar(30),v.pulse_bpm) AS pulseBpm,
            CONVERT(varchar(30),v.respiratory_rate_bpm) AS respiratoryRateBpm,
            CONVERT(varchar(30),v.systolic_bp_mmhg) AS systolicBpMmhg,
            CONVERT(varchar(30),v.diastolic_bp_mmhg) AS diastolicBpMmhg,
            CONVERT(varchar(30),v.spo2_percent) AS spo2Percent,CONVERT(varchar(30),v.height_cm) AS heightCm,
            CONVERT(varchar(30),v.weight_kg) AS weightKg,CONVERT(varchar(30),v.pain_score) AS painScore,
            v.notes,CONVERT(varchar(36),u.public_id) AS measuredByUserPublicId
        FROM dbo.encounter_vital_signs v JOIN dbo.users u ON u.user_id=v.measured_by_user_id
        WHERE v.encounter_id=@encounter_id ORDER BY v.vital_sign_id
        FOR JSON PATH,INCLUDE_NULL_VALUES);
        SELECT @diagnosis_material=(SELECT CONVERT(varchar(36),dx.public_id) AS publicId,
            dx.diagnosis_code_snapshot AS code,dx.diagnosis_name_snapshot AS name,
            dx.diagnosis_type AS type,dx.is_primary AS isPrimary,dx.notes,
            CONVERT(varchar(33),dx.created_at_utc,126) AS createdAtUtc,
            CONVERT(varchar(36),u.public_id) AS recordedByUserPublicId
        FROM dbo.encounter_diagnoses dx JOIN dbo.users u ON u.user_id=dx.recorded_by_user_id
        WHERE dx.encounter_id=@encounter_id ORDER BY dx.encounter_diagnosis_id
        FOR JSON PATH,INCLUDE_NULL_VALUES);
        SELECT @service_material=(SELECT CONVERT(varchar(36),es.public_id) AS publicId,
            CONVERT(varchar(36),svc.public_id) AS servicePublicId,es.service_code_snapshot AS code,
            es.service_name_snapshot AS name,es.service_type_snapshot AS type,
            CONVERT(varchar(40),es.quantity) AS quantity,CONVERT(varchar(40),es.unit_price_snapshot) AS unitPrice,
            CONVERT(varchar(40),es.discount_amount) AS discountAmount,es.status,es.notes,
            CONVERT(varchar(33),es.ordered_at_utc,126) AS orderedAtUtc,
            CONVERT(varchar(33),es.performed_at_utc,126) AS performedAtUtc,
            CONVERT(varchar(33),es.cancelled_at_utc,126) AS cancelledAtUtc,es.cancellation_reason AS cancellationReason,
            CONVERT(varchar(36),ordered_user.public_id) AS orderedByUserPublicId,
            CONVERT(varchar(36),performed_user.public_id) AS performedByUserPublicId,
            CONVERT(varchar(36),cancelled_user.public_id) AS cancelledByUserPublicId
        FROM dbo.encounter_services es JOIN dbo.services svc ON svc.service_id=es.service_id
        JOIN dbo.users ordered_user ON ordered_user.user_id=es.ordered_by_user_id
        LEFT JOIN dbo.users performed_user ON performed_user.user_id=es.performed_by_user_id
        LEFT JOIN dbo.users cancelled_user ON cancelled_user.user_id=es.cancelled_by_user_id
        WHERE es.encounter_id=@encounter_id ORDER BY es.encounter_service_id
        FOR JSON PATH,INCLUDE_NULL_VALUES);
        SELECT @result_material=(SELECT CONVERT(varchar(36),sr.public_id) AS publicId,
            CONVERT(varchar(36),es.public_id) AS encounterServicePublicId,sr.result_version AS resultVersion,
            sr.status,sr.summary,sr.conclusion,sr.result_json AS resultJson,
            CONVERT(varchar(33),sr.entered_at_utc,126) AS enteredAtUtc,
            CONVERT(varchar(33),sr.verified_at_utc,126) AS verifiedAtUtc,
            CONVERT(varchar(36),entered_user.public_id) AS enteredByUserPublicId,
            CONVERT(varchar(36),verified_user.public_id) AS verifiedByUserPublicId,
            rv.item_code AS valueCode,rv.item_name AS valueName,rv.value_text AS valueText,
            CONVERT(varchar(80),rv.value_numeric) AS valueNumeric,rv.unit,rv.reference_range AS referenceRange,
            rv.abnormal_flag AS abnormalFlag,rv.display_order AS displayOrder
        FROM dbo.service_results sr JOIN dbo.encounter_services es ON es.encounter_service_id=sr.encounter_service_id
        JOIN dbo.users entered_user ON entered_user.user_id=sr.entered_by_user_id
        LEFT JOIN dbo.users verified_user ON verified_user.user_id=sr.verified_by_user_id
        LEFT JOIN dbo.service_result_values rv ON rv.service_result_id=sr.service_result_id
        WHERE es.encounter_id=@encounter_id ORDER BY sr.service_result_id,rv.service_result_value_id
        FOR JSON PATH,INCLUDE_NULL_VALUES);
        SELECT @rx_material=(SELECT CONVERT(varchar(36),p.public_id) AS prescriptionPublicId,
            p.prescription_code AS prescriptionCode,CONVERT(varchar(33),p.issued_at_utc,126) AS issuedAtUtc,
            CONVERT(char(10),p.valid_until,23) AS validUntil,p.clinical_notes AS clinicalNotes,
            p.general_instructions AS generalInstructions,CONVERT(varchar(36),pi.public_id) AS itemPublicId,
            CONVERT(varchar(36),m.public_id) AS medicinePublicId,pi.medicine_name_snapshot AS medicineName,
            pi.strength_snapshot AS strength,pi.dosage_form_snapshot AS dosageForm,pi.route_snapshot AS route,
            CONVERT(varchar(40),pi.prescribed_quantity) AS prescribedQuantity,pi.dose,pi.frequency,
            pi.duration_days AS durationDays,pi.timing_instruction AS timingInstruction,
            pi.usage_instruction AS usageInstruction,pi.sort_order AS sortOrder
        FROM dbo.prescriptions p LEFT JOIN dbo.prescription_items pi ON pi.prescription_id=p.prescription_id
        LEFT JOIN dbo.medicines m ON m.medicine_id=pi.medicine_id
        WHERE p.encounter_id=@encounter_id ORDER BY p.prescription_id,pi.prescription_item_id
        FOR JSON PATH,INCLUDE_NULL_VALUES);
        SELECT @attachment_material=(SELECT a.storage_key AS storageKey,a.file_name AS fileName,a.mime_type AS mimeType,
            a.byte_size AS byteSize,CONVERT(varchar(64),a.sha256_hash,2) AS sha256,a.category,a.description,
            CONVERT(varchar(36),es.public_id) AS encounterServicePublicId,
            CONVERT(varchar(36),u.public_id) AS uploadedByUserPublicId,
            CONVERT(varchar(33),a.uploaded_at_utc,126) AS uploadedAtUtc
        FROM dbo.medical_attachments a LEFT JOIN dbo.encounter_services es ON es.encounter_service_id=a.encounter_service_id
        JOIN dbo.users u ON u.user_id=a.uploaded_by_user_id
        WHERE a.encounter_id=@encounter_id ORDER BY a.medical_attachment_id
        FOR JSON PATH,INCLUDE_NULL_VALUES);
        SELECT @staff_material=(SELECT CONVERT(varchar(36),emp.public_id) AS employeePublicId,
            assignment.assignment_role AS assignmentRole,
            CONVERT(varchar(33),assignment.assigned_at_utc,126) AS assignedAtUtc,
            CONVERT(varchar(33),assignment.ended_at_utc,126) AS endedAtUtc
        FROM dbo.encounter_staff_assignments assignment
        JOIN dbo.employees emp ON emp.employee_id=assignment.employee_id
        WHERE assignment.encounter_id=@encounter_id ORDER BY assignment.encounter_staff_assignment_id
        FOR JSON PATH,INCLUDE_NULL_VALUES);
        SET @canonical=CONCAT(N'CLINIC_RECORD_V3|BASE|',COALESCE(@base_material,N'{}'),
            N'|VITALS|',COALESCE(@vital_material,N'[]'),N'|DIAGNOSES|',COALESCE(@diagnosis_material,N'[]'),
            N'|SERVICES|',COALESCE(@service_material,N'[]'),N'|RESULTS|',COALESCE(@result_material,N'[]'),
            N'|PRESCRIPTIONS|',COALESCE(@rx_material,N'[]'),N'|ATTACHMENTS|',COALESCE(@attachment_material,N'[]'),
            N'|STAFF|',COALESCE(@staff_material,N'[]'));
    END
    ELSE THROW 53265,N'Phiên bản canonical manifest không được hỗ trợ.',1;

    SET @payload_sha256=HASHBYTES('SHA2_256',@canonical);
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_sign_encounter
    @actor_user_id bigint,
    @encounter_id bigint,
    @signature_type varchar(30)='HASH_ATTESTATION',
    @signature_algorithm varchar(50)=NULL,
    @signature_value varbinary(max)=NULL,
    @certificate_thumbprint varchar(128)=NULL,
    @payload_sha256 binary(32) OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @branch_id bigint,@doctor_user_id bigint;
    SELECT @branch_id=e.branch_id,@doctor_user_id=emp.user_id
    FROM dbo.encounters e JOIN dbo.doctors d ON d.doctor_id=e.attending_doctor_id
    JOIN dbo.employees emp ON emp.employee_id=d.employee_id WHERE e.encounter_id=@encounter_id;
    EXEC dbo.sp_assert_permission @actor_user_id,'ENCOUNTERS_SIGN',@branch_id;
    IF @doctor_user_id IS NULL OR @doctor_user_id<>@actor_user_id
        THROW 53241,N'Chỉ bác sĩ phụ trách có tài khoản liên kết mới được ký.',1;
    IF @signature_type NOT IN ('HASH_ATTESTATION','DIGITAL_SIGNATURE')
        THROW 53242,N'Loại chữ ký không hợp lệ.',1;
    IF @signature_type='DIGITAL_SIGNATURE'
       AND (@signature_value IS NULL OR @signature_algorithm IS NULL OR @certificate_thumbprint IS NULL)
        THROW 53243,N'Chữ ký số thiếu giá trị, thuật toán hoặc certificate thumbprint.',1;

    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @status varchar(20);
        SELECT @status=status
        FROM dbo.encounters WITH (UPDLOCK,HOLDLOCK) WHERE encounter_id=@encounter_id;
        IF @status='SIGNED'
        BEGIN
            SELECT @payload_sha256=payload_sha256 FROM dbo.encounter_signatures WHERE encounter_id=@encounter_id;
            COMMIT TRANSACTION; RETURN;
        END;
        IF @status<>'COMPLETED' THROW 53244,N'Chỉ ký lượt khám đã COMPLETED.',1;
        IF EXISTS (SELECT 1 FROM dbo.encounter_services
                   WHERE encounter_id=@encounter_id AND status NOT IN ('COMPLETED','CANCELLED'))
            THROW 53245,N'Còn dịch vụ chưa chốt.',1;
        IF EXISTS
        (
            SELECT 1 FROM dbo.service_results sr
            JOIN dbo.encounter_services es ON es.encounter_service_id=sr.encounter_service_id
            WHERE es.encounter_id=@encounter_id AND sr.status IN ('DRAFT','PRELIMINARY')
        ) THROW 53246,N'Còn kết quả DRAFT/PRELIMINARY.',1;
        IF EXISTS (SELECT 1 FROM dbo.prescriptions WHERE encounter_id=@encounter_id AND status='DRAFT')
            THROW 53247,N'Còn đơn thuốc DRAFT.',1;

        EXEC dbo.sp_compute_encounter_signature_hash @encounter_id=@encounter_id,
            @canonical_schema_version='CLINIC_RECORD_V3',@payload_sha256=@payload_sha256 OUTPUT;

        UPDATE dbo.encounters
           SET status='SIGNED',signed_at_utc=SYSUTCDATETIME(),signed_by_user_id=@actor_user_id,
               updated_at_utc=SYSUTCDATETIME()
         WHERE encounter_id=@encounter_id;
        INSERT dbo.encounter_signatures
            (encounter_id,canonical_schema_version,payload_sha256,signature_type,
             signature_algorithm,signature_value,certificate_thumbprint,signed_by_user_id)
        VALUES
            (@encounter_id,'CLINIC_RECORD_V3',@payload_sha256,@signature_type,
             @signature_algorithm,@signature_value,@certificate_thumbprint,@actor_user_id);

        DECLARE @entity_id varchar(100);
        SELECT @entity_id=CONVERT(varchar(36),public_id) FROM dbo.encounters WHERE encounter_id=@encounter_id;
        DECLARE @audit_json nvarchar(max)=CONCAT(N'{"sha256":"',CONVERT(varchar(64),@payload_sha256,2),
                                                 N'","signature_type":"',@signature_type,N'"}');
        EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'ENCOUNTER_SIGNED','ENCOUNTER',
             @entity_id,NULL,@audit_json;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_add_encounter_amendment
    @actor_user_id bigint,
    @encounter_id bigint,
    @reason nvarchar(1000),
    @amendment_content nvarchar(max),
    @signature_algorithm varchar(50)=NULL,
    @signature_value varbinary(max)=NULL,
    @encounter_amendment_id bigint OUTPUT,
    @amendment_hash binary(32) OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF NULLIF(LTRIM(RTRIM(@reason)),N'') IS NULL OR NULLIF(LTRIM(RTRIM(@amendment_content)),N'') IS NULL
        THROW 53248,N'Lý do và nội dung phụ lục là bắt buộc.',1;
    DECLARE @branch_id bigint,@doctor_user_id bigint;
    SELECT @branch_id=e.branch_id,@doctor_user_id=emp.user_id
    FROM dbo.encounters e JOIN dbo.doctors d ON d.doctor_id=e.attending_doctor_id
    JOIN dbo.employees emp ON emp.employee_id=d.employee_id WHERE e.encounter_id=@encounter_id;
    EXEC dbo.sp_assert_permission @actor_user_id,'ENCOUNTERS_AMEND',@branch_id;
    IF @doctor_user_id IS NULL OR @doctor_user_id<>@actor_user_id
        THROW 53249,N'Chỉ bác sĩ đã ký hồ sơ được thêm phụ lục.',1;

    BEGIN TRY
        BEGIN TRANSACTION;
        IF NOT EXISTS (SELECT 1 FROM dbo.encounters WITH (UPDLOCK,HOLDLOCK)
                       WHERE encounter_id=@encounter_id AND status='SIGNED' AND signed_by_user_id=@actor_user_id)
            THROW 53250,N'Hồ sơ chưa ký hoặc không do người dùng này ký.',1;
        DECLARE @lock_result int,@resource nvarchar(255)=CONCAT(N'encounter-amendment:',@encounter_id);
        EXEC @lock_result=sys.sp_getapplock @Resource=@resource,@LockMode='Exclusive',
             @LockOwner='Transaction',@LockTimeout=10000;
        IF @lock_result<0 THROW 53251,N'Không thể khóa chuỗi phụ lục.',1;

        DECLARE @amendment_no int,@previous_hash binary(32),@amended_at datetime2(3)=SYSUTCDATETIME();
        SELECT TOP(1) @amendment_no=amendment_no+1,@previous_hash=amendment_hash
        FROM dbo.encounter_amendments WITH (UPDLOCK,HOLDLOCK)
        WHERE encounter_id=@encounter_id ORDER BY amendment_no DESC;
        IF @amendment_no IS NULL
        BEGIN
            SET @amendment_no=1;
            SELECT @previous_hash=payload_sha256 FROM dbo.encounter_signatures WHERE encounter_id=@encounter_id;
        END;
        SET @amendment_hash=HASHBYTES('SHA2_256',CONCAT(
            CONVERT(varchar(64),@previous_hash,2),'|',@amendment_no,'|',@reason,'|',
            @amendment_content,'|',@actor_user_id,'|',CONVERT(varchar(33),@amended_at,126)));
        INSERT dbo.encounter_amendments
            (encounter_id,amendment_no,reason,amendment_content,previous_chain_hash,
             amendment_hash,signature_algorithm,signature_value,amended_by_user_id,amended_at_utc)
        VALUES
            (@encounter_id,@amendment_no,@reason,@amendment_content,@previous_hash,
             @amendment_hash,@signature_algorithm,@signature_value,@actor_user_id,@amended_at);
        SET @encounter_amendment_id=SCOPE_IDENTITY();

        DECLARE @entity_id varchar(100),@encounter_public_id varchar(36);
        SELECT @entity_id=CONVERT(varchar(36),public_id) FROM dbo.encounter_amendments
        WHERE encounter_amendment_id=@encounter_amendment_id;
        SELECT @encounter_public_id=CONVERT(varchar(36),public_id) FROM dbo.encounters WHERE encounter_id=@encounter_id;
        DECLARE @audit_json nvarchar(max)=CONCAT(N'{"encounterPublicId":"',@encounter_public_id,
                                                 N'","amendmentNo":',@amendment_no,N'}');
        EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'ENCOUNTER_AMENDMENT_ADDED',
             'ENCOUNTER_AMENDMENT',@entity_id,NULL,@audit_json;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

/* Clinical API boundary: public identifiers and care-team scoped reads. */
CREATE OR ALTER PROCEDURE dbo.sp_clinic_clinical_branches
    @actor_user_id bigint
AS
BEGIN
    SET NOCOUNT ON;
    SELECT CONVERT(varchar(36),b.public_id) AS publicId,b.branch_code AS code,
           b.branch_name AS name,b.timezone_name AS timezoneName,
           b.medical_license_no AS medicalLicenseNo,b.phone,b.email,b.address_line AS addressLine,
           b.ward,b.district,b.province
    FROM dbo.branches b
    JOIN dbo.doctor_branch_assignments dba ON dba.branch_id=b.branch_id AND dba.is_active=1
    JOIN dbo.doctors d ON d.doctor_id=dba.doctor_id AND d.is_active=1
    JOIN dbo.employees emp ON emp.employee_id=d.employee_id AND emp.user_id=@actor_user_id
       AND emp.is_active=1 AND emp.employment_status='ACTIVE'
    WHERE b.is_active=1 AND dba.effective_from<=CONVERT(date,SYSUTCDATETIME() AT TIME ZONE 'UTC' AT TIME ZONE b.timezone_name)
      AND (dba.effective_to IS NULL OR dba.effective_to>=CONVERT(date,SYSUTCDATETIME() AT TIME ZONE 'UTC' AT TIME ZONE b.timezone_name))
      AND EXISTS (SELECT 1 FROM dbo.v_clinic_principal_v1 p WHERE p.user_id=@actor_user_id
          AND p.permission_code='ENCOUNTERS_CLINICAL'
          AND (p.role_branch_id IS NULL OR p.role_branch_id=b.branch_id))
    GROUP BY b.public_id,b.branch_code,b.branch_name,b.timezone_name,b.medical_license_no,b.phone,b.email,
             b.address_line,b.ward,b.district,b.province
    ORDER BY b.branch_name;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_list_encounters
    @actor_user_id bigint,
    @branch_public_id uniqueidentifier,
    @statuses varchar(200)
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @branch_id bigint=(SELECT branch_id FROM dbo.branches WHERE public_id=@branch_public_id AND is_active=1),
            @doctor_id bigint=(SELECT d.doctor_id FROM dbo.doctors d JOIN dbo.employees emp ON emp.employee_id=d.employee_id
                WHERE emp.user_id=@actor_user_id AND emp.is_active=1 AND emp.employment_status='ACTIVE' AND d.is_active=1);
    IF @branch_id IS NULL THROW 53801,N'Chi nhánh không tồn tại.',1;
    EXEC dbo.sp_assert_permission @actor_user_id,'ENCOUNTERS_CLINICAL',@branch_id;
    IF @doctor_id IS NULL THROW 53260,N'Chỉ bác sĩ có hồ sơ nhân sự được xem danh sách lượt khám.',1;
    SELECT TOP(100) CONVERT(varchar(36),e.public_id) AS publicId,e.encounter_code AS code,
           e.encounter_source AS source,e.status,e.arrived_at_utc AS arrivedAtUtc,
           e.started_at_utc AS startedAtUtc,e.completed_at_utc AS completedAtUtc,e.chief_complaint AS chiefComplaint,
           CONVERT(varchar(36),p.public_id) AS patientPublicId,p.patient_code AS patientCode,
           p.full_name AS patientName,p.date_of_birth AS patientDateOfBirth,p.gender AS patientGender,
           CONVERT(varchar(36),d.public_id) AS doctorPublicId,emp.full_name AS doctorName,
           CONVERT(varchar(36),r.public_id) AS roomPublicId,r.room_name AS roomName,
           qt.display_number AS queueDisplayNumber,qt.status AS queueStatus
    FROM dbo.encounters e JOIN dbo.patients p ON p.patient_id=e.patient_id
    JOIN dbo.doctors d ON d.doctor_id=e.attending_doctor_id
    JOIN dbo.employees emp ON emp.employee_id=d.employee_id
    LEFT JOIN dbo.rooms r ON r.room_id=e.room_id
    LEFT JOIN dbo.queue_tickets qt ON qt.encounter_id=e.encounter_id
    WHERE e.branch_id=@branch_id AND e.attending_doctor_id=@doctor_id
      AND e.status IN (SELECT LTRIM(RTRIM(value)) FROM STRING_SPLIT(@statuses,','))
    ORDER BY e.arrived_at_utc DESC,e.encounter_id DESC;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_get_encounter
    @actor_user_id bigint,
    @encounter_public_id uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @encounter_id bigint,@branch_id bigint,@doctor_user_id bigint,@doctor_id bigint;
    SELECT @encounter_id=e.encounter_id,@branch_id=e.branch_id,@doctor_id=e.attending_doctor_id,
           @doctor_user_id=emp.user_id
    FROM dbo.encounters e JOIN dbo.doctors d ON d.doctor_id=e.attending_doctor_id
    JOIN dbo.employees emp ON emp.employee_id=d.employee_id WHERE e.public_id=@encounter_public_id;
    IF @encounter_id IS NULL THROW 53802,N'Lượt khám không tồn tại.',1;
    EXEC dbo.sp_assert_permission @actor_user_id,'ENCOUNTERS_CLINICAL',@branch_id;
    IF @doctor_user_id IS NULL OR @doctor_user_id<>@actor_user_id
        THROW 53261,N'Chỉ bác sĩ phụ trách được đọc hồ sơ khám.',1;

    DECLARE @signature_schema varchar(30),@stored_signature_hash binary(32),
            @computed_signature_hash binary(32),@signature_is_verified bit=NULL;
    SELECT @signature_schema=canonical_schema_version,@stored_signature_hash=payload_sha256
    FROM dbo.encounter_signatures WHERE encounter_id=@encounter_id;
    IF @signature_schema IS NOT NULL
    BEGIN
        EXEC dbo.sp_compute_encounter_signature_hash @encounter_id=@encounter_id,
            @canonical_schema_version=@signature_schema,@payload_sha256=@computed_signature_hash OUTPUT;
        SET @signature_is_verified=IIF(@computed_signature_hash=@stored_signature_hash,1,0);
    END;

    SELECT CONVERT(varchar(36),e.public_id) AS publicId,e.encounter_code AS code,
           e.encounter_source AS source,e.status,e.arrived_at_utc AS arrivedAtUtc,
           e.started_at_utc AS startedAtUtc,e.completed_at_utc AS completedAtUtc,e.signed_at_utc AS signedAtUtc,
           release_state.released_at_utc AS patientReleasedAtUtc,release_user.display_name AS patientReleasedBy,
           e.chief_complaint AS chiefComplaint,e.history_of_present_illness AS historyOfPresentIllness,
           e.physical_examination AS physicalExamination,e.clinical_assessment AS clinicalAssessment,
           e.treatment_plan AS treatmentPlan,e.follow_up_instructions AS followUpInstructions,
           e.follow_up_date AS followUpDate,e.row_ver AS rowVersion,
           CONVERT(varchar(36),p.public_id) AS patientPublicId,p.patient_code AS patientCode,
           p.full_name AS patientName,p.date_of_birth AS patientDateOfBirth,p.gender AS patientGender,
           CONVERT(varchar(36),d.public_id) AS doctorPublicId,emp.full_name AS doctorName,
           CONVERT(varchar(36),r.public_id) AS roomPublicId,r.room_name AS roomName,
           qt.display_number AS queueDisplayNumber,qt.status AS queueStatus,
           sig.canonical_schema_version AS signatureSchemaVersion,sig.payload_sha256 AS signatureSha256,
           sig.signed_at_utc AS signatureSignedAtUtc,@signature_is_verified AS signatureIsVerified
    FROM dbo.encounters e JOIN dbo.patients p ON p.patient_id=e.patient_id
    JOIN dbo.doctors d ON d.doctor_id=e.attending_doctor_id
    JOIN dbo.employees emp ON emp.employee_id=d.employee_id
    LEFT JOIN dbo.rooms r ON r.room_id=e.room_id
    LEFT JOIN dbo.queue_tickets qt ON qt.encounter_id=e.encounter_id
    LEFT JOIN dbo.encounter_signatures sig ON sig.encounter_id=e.encounter_id
    LEFT JOIN dbo.clinical_record_releases release_state ON release_state.encounter_id=e.encounter_id
    LEFT JOIN dbo.users release_user ON release_user.user_id=release_state.released_by_user_id
    WHERE e.encounter_id=@encounter_id;

    SELECT CONVERT(varchar(36),v.public_id) AS publicId,v.measured_at_utc AS measuredAtUtc,
           v.temperature_c AS temperatureC,v.pulse_bpm AS pulseBpm,v.respiratory_rate_bpm AS respiratoryRateBpm,
           v.systolic_bp_mmhg AS systolicBpMmhg,v.diastolic_bp_mmhg AS diastolicBpMmhg,
           v.spo2_percent AS spo2Percent,v.height_cm AS heightCm,v.weight_kg AS weightKg,v.bmi,
           v.pain_score AS painScore,v.notes,u.display_name AS measuredBy
    FROM dbo.encounter_vital_signs v JOIN dbo.users u ON u.user_id=v.measured_by_user_id
    WHERE v.encounter_id=@encounter_id ORDER BY v.measured_at_utc DESC,v.vital_sign_id DESC;

    SELECT CONVERT(varchar(36),dx.public_id) AS publicId,dx.diagnosis_code_snapshot AS code,
           dx.diagnosis_name_snapshot AS name,dx.diagnosis_type AS type,dx.is_primary AS isPrimary,
           dx.notes,dx.created_at_utc AS createdAtUtc,u.display_name AS recordedBy
    FROM dbo.encounter_diagnoses dx JOIN dbo.users u ON u.user_id=dx.recorded_by_user_id
    WHERE dx.encounter_id=@encounter_id ORDER BY dx.is_primary DESC,dx.created_at_utc,dx.encounter_diagnosis_id;

    SELECT CONVERT(varchar(36),es.public_id) AS publicId,CONVERT(varchar(36),svc.public_id) AS catalogPublicId,
           es.service_code_snapshot AS code,es.service_name_snapshot AS name,es.service_type_snapshot AS type,
           CONVERT(varchar(30),es.quantity) AS quantity,CONVERT(varchar(30),es.unit_price_snapshot) AS unitPrice,
           es.status,es.notes,es.requires_prepayment AS requiresPrepayment,
           pay.payment_number AS prepaymentNumber,pay.paid_at_utc AS prepaidAtUtc,
           es.result_schema_snapshot_json AS resultSchemaJson,
           CONVERT(varchar(36),sr.public_id) AS resultPublicId,
           sr.result_version AS resultVersion,sr.status AS resultStatus,sr.summary AS resultSummary,
           sr.conclusion AS resultConclusion,sr.result_json AS resultJson,sr.verified_at_utc AS resultFinalizedAtUtc
    FROM dbo.encounter_services es JOIN dbo.services svc ON svc.service_id=es.service_id
    LEFT JOIN dbo.encounter_service_prepayments esp ON esp.encounter_service_id=es.encounter_service_id
    LEFT JOIN dbo.payments pay ON pay.payment_id=esp.payment_id AND pay.status='SUCCEEDED'
    OUTER APPLY (SELECT TOP(1) x.* FROM dbo.service_results x
        WHERE x.encounter_service_id=es.encounter_service_id ORDER BY x.result_version DESC) sr
    WHERE es.encounter_id=@encounter_id ORDER BY es.ordered_at_utc,es.encounter_service_id;

    SELECT CONVERT(varchar(36),a.public_id) AS publicId,a.amendment_no AS number,a.reason,
           a.amendment_content AS content,a.amendment_hash AS hash,a.amended_at_utc AS amendedAtUtc,
           u.display_name AS amendedBy
    FROM dbo.encounter_amendments a JOIN dbo.users u ON u.user_id=a.amended_by_user_id
    WHERE a.encounter_id=@encounter_id ORDER BY a.amendment_no;

    DECLARE @business_date date;
    EXEC dbo.sp_get_branch_business_date @branch_id,NULL,@business_date OUTPUT;
    SELECT CONVERT(varchar(36),svc.public_id) AS publicId,svc.service_code AS code,
           svc.service_name AS name,svc.service_type AS type,CONVERT(varchar(30),bp.price_amount) AS priceAmount
    FROM dbo.services svc CROSS APPLY (SELECT TOP(1) p.price_amount FROM dbo.service_branch_prices p
        WHERE p.service_id=svc.service_id AND p.branch_id=@branch_id AND p.is_available=1
          AND p.effective_from<=@business_date AND (p.effective_to IS NULL OR p.effective_to>=@business_date)
        ORDER BY p.effective_from DESC) bp
    WHERE svc.is_active=1 ORDER BY svc.service_name;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_start_encounter
    @actor_user_id bigint,@encounter_public_id uniqueidentifier,@room_public_id uniqueidentifier=NULL,
    @queue_bypass_reason nvarchar(500)=NULL
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @encounter_id bigint=(SELECT encounter_id FROM dbo.encounters WHERE public_id=@encounter_public_id),
            @room_id bigint=(SELECT room_id FROM dbo.rooms WHERE public_id=@room_public_id);
    IF @encounter_id IS NULL THROW 53802,N'Lượt khám không tồn tại.',1;
    IF @room_public_id IS NOT NULL AND @room_id IS NULL THROW 53804,N'Phòng không tồn tại.',1;
    EXEC dbo.sp_start_encounter @actor_user_id=@actor_user_id,@encounter_id=@encounter_id,@room_id=@room_id,
        @queue_bypass_reason=@queue_bypass_reason;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_update_encounter_clinical_notes
    @actor_user_id bigint,@encounter_public_id uniqueidentifier,@expected_row_ver binary(8),
    @history_of_present_illness nvarchar(max)=NULL,@physical_examination nvarchar(max)=NULL,
    @clinical_assessment nvarchar(max)=NULL,@treatment_plan nvarchar(max)=NULL,
    @follow_up_instructions nvarchar(max)=NULL,@follow_up_date date=NULL
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @encounter_id bigint=(SELECT encounter_id FROM dbo.encounters WHERE public_id=@encounter_public_id);
    IF @encounter_id IS NULL THROW 53802,N'Lượt khám không tồn tại.',1;
    EXEC dbo.sp_update_encounter_clinical_notes @actor_user_id=@actor_user_id,@encounter_id=@encounter_id,
        @expected_row_ver=@expected_row_ver,
        @history_of_present_illness=@history_of_present_illness,@physical_examination=@physical_examination,
        @clinical_assessment=@clinical_assessment,@treatment_plan=@treatment_plan,
        @follow_up_instructions=@follow_up_instructions,@follow_up_date=@follow_up_date;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_add_vital_signs
    @actor_user_id bigint,@encounter_public_id uniqueidentifier,@temperature_c decimal(4,1)=NULL,
    @pulse_bpm smallint=NULL,@respiratory_rate_bpm smallint=NULL,@systolic_bp_mmhg smallint=NULL,
    @diastolic_bp_mmhg smallint=NULL,@spo2_percent decimal(5,2)=NULL,@height_cm decimal(6,2)=NULL,
    @weight_kg decimal(6,2)=NULL,@pain_score tinyint=NULL,@notes nvarchar(500)=NULL,
    @vital_sign_public_id uniqueidentifier OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @encounter_id bigint=(SELECT encounter_id FROM dbo.encounters WHERE public_id=@encounter_public_id),@vital_sign_id bigint;
    IF @encounter_id IS NULL THROW 53802,N'Lượt khám không tồn tại.',1;
    IF @temperature_c IS NULL AND @pulse_bpm IS NULL AND @respiratory_rate_bpm IS NULL
       AND @systolic_bp_mmhg IS NULL AND @diastolic_bp_mmhg IS NULL AND @spo2_percent IS NULL
       AND @height_cm IS NULL AND @weight_kg IS NULL AND @pain_score IS NULL
        THROW 53805,N'Cần ít nhất một chỉ số sinh hiệu.',1;
    EXEC dbo.sp_add_vital_signs @actor_user_id=@actor_user_id,@encounter_id=@encounter_id,
        @temperature_c=@temperature_c,@pulse_bpm=@pulse_bpm,@respiratory_rate_bpm=@respiratory_rate_bpm,
        @systolic_bp_mmhg=@systolic_bp_mmhg,@diastolic_bp_mmhg=@diastolic_bp_mmhg,
        @spo2_percent=@spo2_percent,@height_cm=@height_cm,@weight_kg=@weight_kg,
        @pain_score=@pain_score,@notes=@notes,@vital_sign_id=@vital_sign_id OUTPUT;
    SELECT @vital_sign_public_id=public_id FROM dbo.encounter_vital_signs WHERE vital_sign_id=@vital_sign_id;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_add_encounter_diagnosis
    @actor_user_id bigint,@encounter_public_id uniqueidentifier,@diagnosis_code varchar(30),
    @diagnosis_name nvarchar(500),@diagnosis_type varchar(20),@is_primary bit=0,
    @notes nvarchar(1000)=NULL,@diagnosis_public_id uniqueidentifier OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @encounter_id bigint=(SELECT encounter_id FROM dbo.encounters WHERE public_id=@encounter_public_id),@diagnosis_id bigint;
    IF @encounter_id IS NULL THROW 53802,N'Lượt khám không tồn tại.',1;
    EXEC dbo.sp_add_encounter_diagnosis @actor_user_id=@actor_user_id,@encounter_id=@encounter_id,
        @diagnosis_code=@diagnosis_code,@diagnosis_name=@diagnosis_name,@diagnosis_type=@diagnosis_type,
        @is_primary=@is_primary,@notes=@notes,@encounter_diagnosis_id=@diagnosis_id OUTPUT;
    SELECT @diagnosis_public_id=public_id FROM dbo.encounter_diagnoses WHERE encounter_diagnosis_id=@diagnosis_id;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_order_encounter_service
    @actor_user_id bigint,@encounter_public_id uniqueidentifier,@service_public_id uniqueidentifier,
    @quantity decimal(12,3)=1,@notes nvarchar(1000)=NULL,@encounter_service_public_id uniqueidentifier OUTPUT,
    @requires_prepayment bit=0
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @encounter_id bigint=(SELECT encounter_id FROM dbo.encounters WHERE public_id=@encounter_public_id),
            @service_id bigint=(SELECT service_id FROM dbo.services WHERE public_id=@service_public_id),@encounter_service_id bigint;
    IF @encounter_id IS NULL THROW 53802,N'Lượt khám không tồn tại.',1;
    IF @service_id IS NULL THROW 53803,N'Dịch vụ không tồn tại.',1;
    EXEC dbo.sp_order_encounter_service @actor_user_id=@actor_user_id,@encounter_id=@encounter_id,
        @service_id=@service_id,@quantity=@quantity,@notes=@notes,@encounter_service_id=@encounter_service_id OUTPUT,
        @requires_prepayment=@requires_prepayment;
    SELECT @encounter_service_public_id=public_id FROM dbo.encounter_services WHERE encounter_service_id=@encounter_service_id;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_finalize_service_result
    @actor_user_id bigint,@encounter_service_public_id uniqueidentifier,@summary nvarchar(max)=NULL,
    @conclusion nvarchar(max)=NULL,@result_json nvarchar(max)=NULL,@service_result_public_id uniqueidentifier OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @encounter_service_id bigint,@result_schema_json nvarchar(max),@service_result_id bigint;
    SELECT @encounter_service_id=encounter_service_id,
           @result_schema_json=result_schema_snapshot_json
    FROM dbo.encounter_services WHERE public_id=@encounter_service_public_id;
    IF @encounter_service_id IS NULL THROW 53803,N'Chỉ định không tồn tại.',1;
    /* Fast feedback only; the internal command repeats this check under the row lock. */
    EXEC dbo.sp_assert_service_result_schema @schema_json=@result_schema_json,
         @result_json=@result_json,@validate_result=1;
    EXEC dbo.sp_finalize_service_result @actor_user_id=@actor_user_id,@encounter_service_id=@encounter_service_id,
        @summary=@summary,@conclusion=@conclusion,@result_json=@result_json,@service_result_id=@service_result_id OUTPUT;
    SELECT @service_result_public_id=public_id FROM dbo.service_results WHERE service_result_id=@service_result_id;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_complete_encounter
    @actor_user_id bigint,@encounter_public_id uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @encounter_id bigint=(SELECT encounter_id FROM dbo.encounters WHERE public_id=@encounter_public_id);
    IF @encounter_id IS NULL THROW 53802,N'Lượt khám không tồn tại.',1;
    EXEC dbo.sp_complete_encounter @actor_user_id=@actor_user_id,@encounter_id=@encounter_id;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_sign_encounter
    @actor_user_id bigint,@encounter_public_id uniqueidentifier,@payload_sha256 binary(32) OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @encounter_id bigint=(SELECT encounter_id FROM dbo.encounters WHERE public_id=@encounter_public_id);
    IF @encounter_id IS NULL THROW 53802,N'Lượt khám không tồn tại.',1;
    EXEC dbo.sp_sign_encounter @actor_user_id=@actor_user_id,@encounter_id=@encounter_id,
        @payload_sha256=@payload_sha256 OUTPUT;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_add_encounter_amendment
    @actor_user_id bigint,@encounter_public_id uniqueidentifier,@reason nvarchar(1000),
    @amendment_content nvarchar(max),@amendment_public_id uniqueidentifier OUTPUT,@amendment_hash binary(32) OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @encounter_id bigint=(SELECT encounter_id FROM dbo.encounters WHERE public_id=@encounter_public_id),
            @amendment_id bigint;
    IF @encounter_id IS NULL THROW 53802,N'Lượt khám không tồn tại.',1;
    EXEC dbo.sp_add_encounter_amendment @actor_user_id=@actor_user_id,@encounter_id=@encounter_id,
        @reason=@reason,@amendment_content=@amendment_content,
        @encounter_amendment_id=@amendment_id OUTPUT,@amendment_hash=@amendment_hash OUTPUT;
    SELECT @amendment_public_id=public_id FROM dbo.encounter_amendments WHERE encounter_amendment_id=@amendment_id;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_cancel_encounter
    @actor_user_id bigint,@encounter_public_id uniqueidentifier,@reason nvarchar(500)
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @encounter_id bigint=(SELECT encounter_id FROM dbo.encounters WHERE public_id=@encounter_public_id);
    IF @encounter_id IS NULL THROW 53802,N'Lượt khám không tồn tại.',1;
    EXEC dbo.sp_cancel_encounter @actor_user_id=@actor_user_id,@encounter_id=@encounter_id,@reason=@reason;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_cancel_encounter
    @actor_user_id bigint,
    @encounter_id bigint,
    @reason nvarchar(500)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF LEN(LTRIM(RTRIM(COALESCE(@reason,N''))))<10
        THROW 53252,N'Lý do hủy lượt khám phải có ít nhất 10 ký tự.',1;
    DECLARE @branch_id bigint;
    SELECT @branch_id=branch_id FROM dbo.encounters WHERE encounter_id=@encounter_id;
    EXEC dbo.sp_assert_permission @actor_user_id,'ENCOUNTERS_CREATE',@branch_id;

    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @status varchar(20),@appointment_id bigint,@encounter_public_id uniqueidentifier;
        SELECT @status=status,@appointment_id=appointment_id,@encounter_public_id=public_id
        FROM dbo.encounters WITH (UPDLOCK,HOLDLOCK) WHERE encounter_id=@encounter_id;
        IF @status='CANCELLED' BEGIN COMMIT TRANSACTION; RETURN; END;
        IF @status NOT IN ('WAITING','IN_PROGRESS')
            THROW 53253,N'Chỉ hủy lượt khám WAITING hoặc IN_PROGRESS.',1;
        IF EXISTS
        (
            SELECT 1 FROM dbo.inventory_movements im
            JOIN dbo.dispensation_items di ON di.dispensation_item_id=im.dispensation_item_id
            JOIN dbo.prescription_items pi ON pi.prescription_item_id=di.prescription_item_id
            JOIN dbo.prescriptions p ON p.prescription_id=pi.prescription_id
            WHERE p.encounter_id=@encounter_id AND im.movement_type='DISPENSE'
              AND NOT EXISTS (SELECT 1 FROM dbo.inventory_movements r WHERE r.reverses_movement_id=im.inventory_movement_id)
        ) THROW 53254,N'Không thể hủy: còn thuốc đã cấp chưa đảo.',1;
        IF EXISTS
        (
            SELECT 1 FROM dbo.invoices i
            JOIN dbo.payment_allocations pa ON pa.invoice_id=i.invoice_id
            JOIN dbo.payments p ON p.payment_id=pa.payment_id AND p.status='SUCCEEDED'
            WHERE i.encounter_id=@encounter_id
        ) THROW 53255,N'Không thể hủy: lượt khám đã có thanh toán.',1;
        IF EXISTS
        (
            SELECT 1 FROM dbo.registration_prepayments rp
            JOIN dbo.payments p ON p.payment_id=rp.payment_id AND p.status='SUCCEEDED'
            OUTER APPLY (SELECT COALESCE(SUM(pr.amount),0) AS refunded
                FROM dbo.registration_refunds rr
                JOIN dbo.payment_refunds pr ON pr.payment_refund_id=rr.payment_refund_id AND pr.status='SUCCEEDED'
                WHERE rr.registration_prepayment_id=rp.registration_prepayment_id) x
            WHERE rp.encounter_id=@encounter_id AND p.amount>x.refunded
        ) THROW 53255,N'Hoàn tiền khám đã thu trước khi hủy lượt.',1;
        IF EXISTS (SELECT 1 FROM dbo.encounter_service_prepayments esp
                   JOIN dbo.encounter_services es ON es.encounter_service_id=esp.encounter_service_id
                   JOIN dbo.payments p ON p.payment_id=esp.payment_id AND p.status='SUCCEEDED'
                   WHERE es.encounter_id=@encounter_id)
            THROW 53255,N'Lượt khám có chỉ định đã thu tiền; cần xử lý hoàn tiền trước khi hủy.',1;

        UPDATE dbo.encounter_services
           SET status='CANCELLED',cancelled_by_user_id=@actor_user_id,
               cancelled_at_utc=SYSUTCDATETIME(),cancellation_reason=@reason
         WHERE encounter_id=@encounter_id AND status IN ('ORDERED','IN_PROGRESS');
        UPDATE dbo.prescriptions
           SET status='CANCELLED',cancelled_by_user_id=@actor_user_id,
               cancelled_at_utc=SYSUTCDATETIME(),cancellation_reason=@reason,
               updated_at_utc=SYSUTCDATETIME()
         WHERE encounter_id=@encounter_id AND status='DRAFT';
        UPDATE dbo.invoices
           SET status='VOID',is_active_invoice=0,voided_at_utc=SYSUTCDATETIME(),
               voided_by_user_id=@actor_user_id,void_reason=@reason,updated_at_utc=SYSUTCDATETIME()
         WHERE encounter_id=@encounter_id AND status='DRAFT';
        UPDATE dbo.encounter_staff_assignments SET ended_at_utc=SYSUTCDATETIME()
         WHERE encounter_id=@encounter_id AND ended_at_utc IS NULL;
        UPDATE dbo.queue_tickets SET status='CANCELLED',completed_at_utc=SYSUTCDATETIME()
         WHERE encounter_id=@encounter_id AND status IN ('WAITING','CALLED','SERVING','SKIPPED');
        UPDATE dbo.appointment_slots SET walk_in_encounter_id=NULL,updated_at_utc=SYSUTCDATETIME()
         WHERE walk_in_encounter_id=@encounter_id;
        DECLARE @appointment_cancelled bit=0;
        IF @appointment_id IS NOT NULL
        BEGIN
            UPDATE dbo.appointments
               SET status='CANCELLED',occupies_slot=0,cancelled_by_user_id=@actor_user_id,
                   cancelled_at_utc=SYSUTCDATETIME(),cancellation_reason=@reason,
                   cancellation_source='STAFF',hold_expires_at_utc=NULL,updated_at_utc=SYSUTCDATETIME()
             WHERE appointment_id=@appointment_id AND status IN ('CHECKED_IN','IN_PROGRESS');
            IF @@ROWCOUNT=1 SET @appointment_cancelled=1;
        END;
        UPDATE dbo.encounters
           SET status='CANCELLED',occupies_appointment=0,is_in_progress=0,
               cancelled_at_utc=SYSUTCDATETIME(),cancelled_by_user_id=@actor_user_id,
               cancellation_reason=@reason,updated_at_utc=SYSUTCDATETIME()
         WHERE encounter_id=@encounter_id;

        INSERT dbo.outbox_events(aggregate_type,aggregate_id,event_type,payload_json)
        VALUES('ENCOUNTER',CONVERT(varchar(36),@encounter_public_id),'ENCOUNTER_CANCELLED',
          CONCAT(N'{"encounterPublicId":"',CONVERT(varchar(36),@encounter_public_id),N'"}'));
        IF @appointment_cancelled=1
        BEGIN
            DECLARE @appointment_public_id uniqueidentifier=(SELECT public_id FROM dbo.appointments WHERE appointment_id=@appointment_id);
            INSERT dbo.outbox_events(aggregate_type,aggregate_id,event_type,payload_json)
            VALUES('APPOINTMENT',CONVERT(varchar(36),@appointment_public_id),'APPOINTMENT_CANCELLED',
              CONCAT(N'{"appointmentPublicId":"',CONVERT(varchar(36),@appointment_public_id),N'"}'));
        END;
        DECLARE @entity_id varchar(100)=CONVERT(varchar(36),@encounter_public_id);
        DECLARE @audit_json nvarchar(max)=CONCAT(N'{"reason":"',STRING_ESCAPE(@reason,'json'),N'"}');
        EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'ENCOUNTER_CANCELLED',
             'ENCOUNTER',@entity_id,NULL,@audit_json;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_release_encounter_to_patient
    @actor_user_id bigint,
    @encounter_public_id uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @encounter_id bigint,@branch_id bigint,@doctor_user_id bigint;
    SELECT @encounter_id=e.encounter_id,@branch_id=e.branch_id,@doctor_user_id=emp.user_id
    FROM dbo.encounters e
    JOIN dbo.doctors d ON d.doctor_id=e.attending_doctor_id
    JOIN dbo.employees emp ON emp.employee_id=d.employee_id
    WHERE e.public_id=@encounter_public_id;
    IF @encounter_id IS NULL THROW 53802,N'Lượt khám không tồn tại.',1;
    EXEC dbo.sp_assert_permission @actor_user_id,'ENCOUNTERS_SIGN',@branch_id;
    IF @doctor_user_id<>@actor_user_id
        THROW 53264,N'Chỉ bác sĩ phụ trách được công bố hồ sơ cho bệnh nhân.',1;

    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @status varchar(20),@released_at_utc datetime2(3);
        SELECT @status=status
        FROM dbo.encounters WITH (UPDLOCK,HOLDLOCK) WHERE encounter_id=@encounter_id;
        SELECT @released_at_utc=released_at_utc FROM dbo.clinical_record_releases WITH (UPDLOCK,HOLDLOCK)
        WHERE encounter_id=@encounter_id;
        IF @released_at_utc IS NOT NULL
        BEGIN
            COMMIT TRANSACTION;
            RETURN;
        END;
        IF @status<>'SIGNED'
            THROW 53263,N'Chỉ công bố hồ sơ đã ký.',1;
        SET @released_at_utc=SYSUTCDATETIME();
        INSERT dbo.clinical_record_releases(encounter_id,released_by_user_id,released_at_utc)
        VALUES(@encounter_id,@actor_user_id,@released_at_utc);

        INSERT dbo.outbox_events(aggregate_type,aggregate_id,event_type,payload_json)
        VALUES('ENCOUNTER',CONVERT(varchar(36),@encounter_public_id),'CLINICAL_RECORD_RELEASED',
          CONCAT(N'{"encounterPublicId":"',CONVERT(varchar(36),@encounter_public_id),
                 N'","releasedAtUtc":"',CONVERT(varchar(33),@released_at_utc,126),N'"}'));
        DECLARE @entity_id varchar(100)=CONVERT(varchar(36),@encounter_public_id);
        DECLARE @audit_json nvarchar(max)=CONCAT(N'{"releasedAtUtc":"',CONVERT(varchar(33),@released_at_utc,126),N'"}');
        EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'CLINICAL_RECORD_RELEASED',
             'ENCOUNTER',@entity_id,NULL,@audit_json;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_list_patient_clinical_records
    @actor_user_id bigint,
    @patient_public_id uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    EXEC dbo.sp_assert_actor @actor_user_id;
    DECLARE @patient_id bigint;
    SELECT @patient_id=p.patient_id
    FROM dbo.patients p
    JOIN dbo.user_patient_access access_link ON access_link.patient_id=p.patient_id
    WHERE p.public_id=@patient_public_id AND access_link.user_id=@actor_user_id
      AND access_link.status='ACTIVE' AND access_link.revoked_at_utc IS NULL
      AND EXISTS
      (
        SELECT 1 FROM dbo.user_roles ur JOIN dbo.roles r ON r.role_id=ur.role_id
        WHERE ur.user_id=@actor_user_id AND ur.is_active=1 AND r.is_active=1 AND r.role_code='PATIENT'
          AND ur.valid_from_utc<=SYSUTCDATETIME()
          AND (ur.valid_to_utc IS NULL OR ur.valid_to_utc>SYSUTCDATETIME())
      );
    IF @patient_id IS NULL THROW 51002,N'Không có quyền xem hồ sơ bệnh nhân.',1;

    SELECT TOP(100) CONVERT(varchar(36),e.public_id) AS publicId,e.encounter_code AS code,
           e.arrived_at_utc AS arrivedAtUtc,e.completed_at_utc AS completedAtUtc,
           e.signed_at_utc AS signedAtUtc,release_state.released_at_utc AS releasedAtUtc,
           e.chief_complaint AS chiefComplaint,
           CONVERT(varchar(36),p.public_id) AS patientPublicId,p.patient_code AS patientCode,
           p.full_name AS patientName,CONVERT(varchar(36),b.public_id) AS branchPublicId,
           b.branch_name AS branchName,b.timezone_name AS timezoneName,
           CONVERT(varchar(36),d.public_id) AS doctorPublicId,emp.full_name AS doctorName,
           primary_dx.diagnosis_code_snapshot AS primaryDiagnosisCode,
           primary_dx.diagnosis_name_snapshot AS primaryDiagnosisName
    FROM dbo.encounters e
    JOIN dbo.patients p ON p.patient_id=e.patient_id
    JOIN dbo.branches b ON b.branch_id=e.branch_id
    JOIN dbo.doctors d ON d.doctor_id=e.attending_doctor_id
    JOIN dbo.employees emp ON emp.employee_id=d.employee_id
    JOIN dbo.clinical_record_releases release_state ON release_state.encounter_id=e.encounter_id
    OUTER APPLY
    (
      SELECT TOP(1) dx.diagnosis_code_snapshot,dx.diagnosis_name_snapshot
      FROM dbo.encounter_diagnoses dx
      WHERE dx.encounter_id=e.encounter_id AND dx.is_primary=1
      ORDER BY dx.encounter_diagnosis_id
    ) primary_dx
    WHERE e.patient_id IN (SELECT patient_id FROM dbo.v_patient_identity_members
                           WHERE canonical_patient_id=@patient_id)
      AND e.status='SIGNED'
    ORDER BY e.arrived_at_utc DESC,e.encounter_id DESC;

    DECLARE @patient_entity_id varchar(100)=CONVERT(varchar(36),@patient_public_id);
    EXEC dbo.sp_write_audit @actor_user_id,NULL,'PATIENT_CLINICAL_HISTORY_READ',
         'PATIENT',@patient_entity_id;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_get_patient_clinical_record
    @actor_user_id bigint,
    @patient_public_id uniqueidentifier,
    @encounter_public_id uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    EXEC dbo.sp_assert_actor @actor_user_id;
    DECLARE @encounter_id bigint;
    SELECT @encounter_id=e.encounter_id
    FROM dbo.encounters e
    JOIN dbo.patients p ON p.patient_id=e.patient_id
    JOIN dbo.v_patient_identity_members member ON member.patient_id=e.patient_id
    JOIN dbo.patients canonical ON canonical.patient_id=member.canonical_patient_id
      AND canonical.public_id=@patient_public_id AND canonical.status='ACTIVE'
    JOIN dbo.user_patient_access access_link ON access_link.patient_id=canonical.patient_id
    JOIN dbo.clinical_record_releases release_state ON release_state.encounter_id=e.encounter_id
    WHERE e.public_id=@encounter_public_id AND e.status='SIGNED'
      AND access_link.user_id=@actor_user_id AND access_link.status='ACTIVE'
      AND access_link.revoked_at_utc IS NULL
      AND EXISTS
      (
        SELECT 1 FROM dbo.user_roles ur JOIN dbo.roles r ON r.role_id=ur.role_id
        WHERE ur.user_id=@actor_user_id AND ur.is_active=1 AND r.is_active=1 AND r.role_code='PATIENT'
          AND ur.valid_from_utc<=SYSUTCDATETIME()
          AND (ur.valid_to_utc IS NULL OR ur.valid_to_utc>SYSUTCDATETIME())
    );
    IF @encounter_id IS NULL THROW 53806,N'Không tìm thấy hồ sơ lâm sàng đã công bố.',1;

    DECLARE @signature_schema varchar(30),@stored_signature_hash binary(32),
            @computed_signature_hash binary(32),@signature_is_verified bit;
    SELECT @signature_schema=canonical_schema_version,@stored_signature_hash=payload_sha256
    FROM dbo.encounter_signatures WHERE encounter_id=@encounter_id;
    EXEC dbo.sp_compute_encounter_signature_hash @encounter_id=@encounter_id,
        @canonical_schema_version=@signature_schema,@payload_sha256=@computed_signature_hash OUTPUT;
    SET @signature_is_verified=IIF(@computed_signature_hash=@stored_signature_hash,1,0);

    SELECT CONVERT(varchar(36),e.public_id) AS publicId,e.encounter_code AS code,
           e.arrived_at_utc AS arrivedAtUtc,e.completed_at_utc AS completedAtUtc,
           e.signed_at_utc AS signedAtUtc,release_state.released_at_utc AS releasedAtUtc,
           e.chief_complaint AS chiefComplaint,e.history_of_present_illness AS historyOfPresentIllness,
           e.physical_examination AS physicalExamination,e.clinical_assessment AS clinicalAssessment,
           e.treatment_plan AS treatmentPlan,e.follow_up_instructions AS followUpInstructions,
           e.follow_up_date AS followUpDate,
           CONVERT(varchar(36),p.public_id) AS patientPublicId,p.patient_code AS patientCode,
           p.full_name AS patientName,p.date_of_birth AS patientDateOfBirth,p.gender AS patientGender,
           CONVERT(varchar(36),b.public_id) AS branchPublicId,b.branch_name AS branchName,
           b.timezone_name AS timezoneName,CONVERT(varchar(36),d.public_id) AS doctorPublicId,
           emp.full_name AS doctorName,sig.canonical_schema_version AS signatureSchemaVersion,
           sig.payload_sha256 AS signatureSha256,sig.signed_at_utc AS signatureSignedAtUtc,
           @signature_is_verified AS signatureIsVerified,
           primary_dx.diagnosis_code_snapshot AS primaryDiagnosisCode,
           primary_dx.diagnosis_name_snapshot AS primaryDiagnosisName
    FROM dbo.encounters e
    JOIN dbo.patients p ON p.patient_id=e.patient_id
    JOIN dbo.branches b ON b.branch_id=e.branch_id
    JOIN dbo.doctors d ON d.doctor_id=e.attending_doctor_id
    JOIN dbo.employees emp ON emp.employee_id=d.employee_id
    JOIN dbo.encounter_signatures sig ON sig.encounter_id=e.encounter_id
    JOIN dbo.clinical_record_releases release_state ON release_state.encounter_id=e.encounter_id
    OUTER APPLY
    (
      SELECT TOP(1) dx.diagnosis_code_snapshot,dx.diagnosis_name_snapshot
      FROM dbo.encounter_diagnoses dx
      WHERE dx.encounter_id=e.encounter_id AND dx.is_primary=1
      ORDER BY dx.encounter_diagnosis_id
    ) primary_dx
    WHERE e.encounter_id=@encounter_id;

    SELECT CONVERT(varchar(36),v.public_id) AS publicId,v.measured_at_utc AS measuredAtUtc,
           v.temperature_c AS temperatureC,v.pulse_bpm AS pulseBpm,
           v.respiratory_rate_bpm AS respiratoryRateBpm,v.systolic_bp_mmhg AS systolicBpMmhg,
           v.diastolic_bp_mmhg AS diastolicBpMmhg,v.spo2_percent AS spo2Percent,
           v.height_cm AS heightCm,v.weight_kg AS weightKg,v.bmi,v.pain_score AS painScore,v.notes
    FROM dbo.encounter_vital_signs v WHERE v.encounter_id=@encounter_id
    ORDER BY v.measured_at_utc DESC,v.vital_sign_id DESC;

    SELECT CONVERT(varchar(36),dx.public_id) AS publicId,dx.diagnosis_code_snapshot AS code,
           dx.diagnosis_name_snapshot AS name,dx.diagnosis_type AS type,dx.is_primary AS isPrimary,
           dx.notes,dx.created_at_utc AS createdAtUtc
    FROM dbo.encounter_diagnoses dx WHERE dx.encounter_id=@encounter_id
    ORDER BY dx.is_primary DESC,dx.created_at_utc,dx.encounter_diagnosis_id;

    SELECT CONVERT(varchar(36),es.public_id) AS publicId,es.service_code_snapshot AS code,
           es.service_name_snapshot AS name,es.service_type_snapshot AS type,es.status,es.notes,
           CONVERT(varchar(36),sr.public_id) AS resultPublicId,sr.result_version AS resultVersion,
           sr.status AS resultStatus,sr.summary AS resultSummary,sr.conclusion AS resultConclusion,
           sr.result_json AS resultJson,release_state.released_at_utc AS resultReleasedAtUtc
    FROM dbo.encounter_services es
    JOIN dbo.clinical_record_releases release_state ON release_state.encounter_id=es.encounter_id
    OUTER APPLY
    (
      SELECT TOP(1) x.* FROM dbo.service_results x
      WHERE x.encounter_service_id=es.encounter_service_id AND x.status IN ('FINAL','AMENDED')
      ORDER BY x.result_version DESC
    ) sr
    WHERE es.encounter_id=@encounter_id AND es.status<>'CANCELLED'
    ORDER BY es.ordered_at_utc,es.encounter_service_id;

    SELECT CONVERT(varchar(36),a.public_id) AS publicId,a.amendment_no AS number,a.reason,
           a.amendment_content AS content,a.amended_at_utc AS amendedAtUtc
    FROM dbo.encounter_amendments a WHERE a.encounter_id=@encounter_id
    ORDER BY a.amendment_no;

    DECLARE @record_entity_id varchar(100)=CONVERT(varchar(36),@encounter_public_id);
    EXEC dbo.sp_write_audit @actor_user_id,NULL,'PATIENT_CLINICAL_RECORD_READ',
         'ENCOUNTER',@record_entity_id;
END;
GO

/*=============================================================================
  17. COMMAND PROCEDURES - ĐƠN THUỐC, CẤP PHÁT VÀ TỒN KHO
=============================================================================*/

CREATE OR ALTER PROCEDURE dbo.sp_create_prescription
    @actor_user_id bigint,
    @encounter_id bigint,
    @valid_days smallint = 7,
    @clinical_notes nvarchar(1000) = NULL,
    @general_instructions nvarchar(1000) = NULL,
    @prescription_id bigint OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF @valid_days NOT BETWEEN 1 AND 90
        THROW 53300, N'Hiệu lực đơn thuốc phải từ 1 đến 90 ngày.', 1;

    DECLARE @branch_id bigint, @patient_id bigint, @doctor_id bigint, @doctor_user_id bigint;
    SELECT @branch_id=e.branch_id, @patient_id=e.patient_id, @doctor_id=e.attending_doctor_id,
           @doctor_user_id=emp.user_id
    FROM dbo.encounters e
    JOIN dbo.doctors d ON d.doctor_id=e.attending_doctor_id
    JOIN dbo.employees emp ON emp.employee_id=d.employee_id
    WHERE e.encounter_id=@encounter_id;
    EXEC dbo.sp_assert_permission @actor_user_id, 'PRESCRIPTIONS_WRITE', @branch_id;
    IF @doctor_user_id IS NULL OR @doctor_user_id<>@actor_user_id
        THROW 53301, N'Chỉ bác sĩ phụ trách có tài khoản liên kết mới được kê đơn.', 1;

    BEGIN TRY
        BEGIN TRANSACTION;
        IF NOT EXISTS (SELECT 1 FROM dbo.encounters WITH (UPDLOCK,HOLDLOCK)
                       WHERE encounter_id=@encounter_id AND status='IN_PROGRESS')
            THROW 53302, N'Chỉ tạo đơn khi lượt khám đang IN_PROGRESS.', 1;

        DECLARE @business_date date, @prescription_code varchar(40);
        EXEC dbo.sp_get_branch_business_date @branch_id,NULL,@business_date OUTPUT;
        EXEC dbo.sp_next_document_number
            @branch_id,'PRESCRIPTION',@business_date,'DT',@prescription_code OUTPUT;

        INSERT dbo.prescriptions
            (prescription_code,encounter_id,patient_id,doctor_id,branch_id,status,
             valid_until,clinical_notes,general_instructions,created_by_user_id)
        VALUES
            (@prescription_code,@encounter_id,@patient_id,@doctor_id,@branch_id,'DRAFT',
             DATEADD(DAY,@valid_days-1,@business_date),@clinical_notes,@general_instructions,@actor_user_id);
        SET @prescription_id=SCOPE_IDENTITY();

        DECLARE @entity_id varchar(100)=CONVERT(varchar(100),@prescription_id);
        EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'PRESCRIPTION_CREATED',
             'PRESCRIPTION',@entity_id;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_add_prescription_item
    @actor_user_id bigint,
    @prescription_id bigint,
    @medicine_id bigint,
    @prescribed_quantity decimal(18,3),
    @dose nvarchar(100),
    @frequency nvarchar(100),
    @duration_days smallint = NULL,
    @timing_instruction nvarchar(200) = NULL,
    @usage_instruction nvarchar(1000),
    @sort_order smallint = 0,
    @prescription_item_id bigint OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @branch_id bigint,@doctor_user_id bigint;
    SELECT @branch_id=p.branch_id,@doctor_user_id=emp.user_id
    FROM dbo.prescriptions p
    JOIN dbo.doctors d ON d.doctor_id=p.doctor_id
    JOIN dbo.employees emp ON emp.employee_id=d.employee_id
    WHERE p.prescription_id=@prescription_id;
    EXEC dbo.sp_assert_permission @actor_user_id,'PRESCRIPTIONS_WRITE',@branch_id;
    IF @doctor_user_id IS NULL OR @doctor_user_id<>@actor_user_id
        THROW 53303,N'Chỉ bác sĩ kê đơn được thêm thuốc.',1;

    BEGIN TRY
        BEGIN TRANSACTION;
        IF NOT EXISTS (SELECT 1 FROM dbo.prescriptions WITH (UPDLOCK,HOLDLOCK)
                       WHERE prescription_id=@prescription_id AND status='DRAFT')
            THROW 53304,N'Đơn thuốc không ở trạng thái DRAFT.',1;
        INSERT dbo.prescription_items
            (prescription_id,medicine_id,medicine_name_snapshot,strength_snapshot,
             dosage_form_snapshot,route_snapshot,prescribed_quantity,dose,frequency,
             duration_days,timing_instruction,usage_instruction,sort_order)
        SELECT @prescription_id,m.medicine_id,
               CONCAT(m.generic_name,CASE WHEN m.brand_name IS NULL THEN N'' ELSE CONCAT(N' (',m.brand_name,N')') END),
               m.strength,m.dosage_form,m.route,@prescribed_quantity,@dose,@frequency,
               @duration_days,@timing_instruction,@usage_instruction,@sort_order
        FROM dbo.medicines m WHERE m.medicine_id=@medicine_id AND m.is_active=1;
        IF @@ROWCOUNT=0 THROW 53305,N'Thuốc không tồn tại hoặc đã ngừng.',1;
        SET @prescription_item_id=SCOPE_IDENTITY();

        DECLARE @entity_id varchar(100)=CONVERT(varchar(100),@prescription_item_id);
        EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'PRESCRIPTION_ITEM_ADDED',
             'PRESCRIPTION_ITEM',@entity_id;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_issue_prescription
    @actor_user_id bigint,
    @prescription_id bigint
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @branch_id bigint,@doctor_user_id bigint;
    SELECT @branch_id=p.branch_id,@doctor_user_id=emp.user_id
    FROM dbo.prescriptions p
    JOIN dbo.doctors d ON d.doctor_id=p.doctor_id
    JOIN dbo.employees emp ON emp.employee_id=d.employee_id
    WHERE p.prescription_id=@prescription_id;
    EXEC dbo.sp_assert_permission @actor_user_id,'PRESCRIPTIONS_WRITE',@branch_id;
    IF @doctor_user_id IS NULL OR @doctor_user_id<>@actor_user_id
        THROW 53306,N'Chỉ bác sĩ kê đơn được phát hành đơn.',1;

    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @status varchar(30),@valid_until date,@encounter_id bigint,@business_date date;
        SELECT @status=status,@valid_until=valid_until,@encounter_id=encounter_id
        FROM dbo.prescriptions WITH (UPDLOCK,HOLDLOCK) WHERE prescription_id=@prescription_id;
        IF @status IN ('ISSUED','PARTIALLY_DISPENSED','DISPENSED')
        BEGIN COMMIT TRANSACTION; RETURN; END;
        IF @status<>'DRAFT' THROW 53307,N'Chỉ phát hành đơn DRAFT.',1;
        IF NOT EXISTS (SELECT 1 FROM dbo.prescription_items WITH (UPDLOCK,HOLDLOCK)
                       WHERE prescription_id=@prescription_id)
            THROW 53308,N'Không thể phát hành đơn rỗng.',1;
        IF NOT EXISTS (SELECT 1 FROM dbo.encounters WHERE encounter_id=@encounter_id AND status='IN_PROGRESS')
            THROW 53309,N'Lượt khám không còn ở trạng thái cho phép phát hành đơn.',1;
        EXEC dbo.sp_get_branch_business_date @branch_id,NULL,@business_date OUTPUT;
        IF @valid_until<@business_date THROW 53310,N'Đơn đã hết hiệu lực theo ngày chi nhánh.',1;

        UPDATE dbo.prescriptions SET status='ISSUED',issued_at_utc=SYSUTCDATETIME(),
               updated_at_utc=SYSUTCDATETIME() WHERE prescription_id=@prescription_id;
        DECLARE @entity_id varchar(100)=CONVERT(varchar(100),@prescription_id);
        EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'PRESCRIPTION_ISSUED',
             'PRESCRIPTION',@entity_id;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_cancel_prescription
    @actor_user_id bigint,
    @prescription_id bigint,
    @reason nvarchar(500)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF NULLIF(LTRIM(RTRIM(@reason)),N'') IS NULL THROW 53311,N'Bắt buộc nhập lý do hủy đơn.',1;
    DECLARE @branch_id bigint,@doctor_user_id bigint;
    SELECT @branch_id=p.branch_id,@doctor_user_id=emp.user_id
    FROM dbo.prescriptions p JOIN dbo.doctors d ON d.doctor_id=p.doctor_id
    JOIN dbo.employees emp ON emp.employee_id=d.employee_id
    WHERE p.prescription_id=@prescription_id;
    EXEC dbo.sp_assert_permission @actor_user_id,'PRESCRIPTIONS_WRITE',@branch_id;
    IF @doctor_user_id IS NULL OR @doctor_user_id<>@actor_user_id
        THROW 53312,N'Chỉ bác sĩ kê đơn được hủy đơn.',1;

    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @status varchar(30);
        SELECT @status=status FROM dbo.prescriptions WITH (UPDLOCK,HOLDLOCK)
        WHERE prescription_id=@prescription_id;
        IF @status='CANCELLED' BEGIN COMMIT TRANSACTION; RETURN; END;
        IF @status NOT IN ('DRAFT','ISSUED') THROW 53313,N'Đơn đã cấp thuốc hoặc hết hạn không thể hủy trực tiếp.',1;
        IF EXISTS (SELECT 1 FROM dbo.prescription_items WHERE prescription_id=@prescription_id AND dispensed_quantity>0)
            THROW 53314,N'Đơn đã có thuốc cấp; phải đảo cấp phát trước.',1;
        IF EXISTS (SELECT 1 FROM dbo.dispensations WHERE prescription_id=@prescription_id AND status='DRAFT')
            THROW 53315,N'Đang có phiên cấp thuốc mở; hãy hủy/đóng phiên trước.',1;

        UPDATE dbo.prescriptions SET status='CANCELLED',cancelled_at_utc=SYSUTCDATETIME(),
               cancelled_by_user_id=@actor_user_id,cancellation_reason=@reason,
               updated_at_utc=SYSUTCDATETIME()
         WHERE prescription_id=@prescription_id;
        DECLARE @entity_id varchar(100)=CONVERT(varchar(100),@prescription_id);
        DECLARE @audit_json nvarchar(max)=CONCAT(N'{"reason":"',STRING_ESCAPE(@reason,'json'),N'"}');
        EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'PRESCRIPTION_CANCELLED',
             'PRESCRIPTION',@entity_id,NULL,@audit_json;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_receive_stock
    @actor_user_id bigint,
    @inventory_location_id bigint,
    @medicine_batch_id bigint,
    @quantity decimal(18,3),
    @reason nvarchar(500)=NULL,
    @inventory_movement_id bigint OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF @quantity<=0 THROW 53316,N'Số lượng nhập phải lớn hơn 0.',1;
    DECLARE @branch_id bigint;
    SELECT @branch_id=branch_id FROM dbo.inventory_locations WHERE inventory_location_id=@inventory_location_id;
    EXEC dbo.sp_assert_permission @actor_user_id,'INVENTORY_MANAGE',@branch_id;

    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @expiry date,@unit_cost decimal(19,2),@business_date date;
        SELECT @expiry=expiry_date,@unit_cost=purchase_price
        FROM dbo.medicine_batches WITH (UPDLOCK,HOLDLOCK)
        WHERE medicine_batch_id=@medicine_batch_id AND status='AVAILABLE';
        IF @expiry IS NULL THROW 53317,N'Lô thuốc không tồn tại hoặc không khả dụng.',1;
        EXEC dbo.sp_get_branch_business_date @branch_id,NULL,@business_date OUTPUT;
        IF @expiry<=@business_date THROW 53318,N'Không được nhập lô đã hết hạn hoặc hết hạn trong ngày.',1;
        IF NOT EXISTS (SELECT 1 FROM dbo.inventory_locations WHERE inventory_location_id=@inventory_location_id AND is_active=1)
            THROW 53319,N'Vị trí kho không hoạt động.',1;

        DECLARE @balance decimal(18,3);
        UPDATE dbo.inventory_balances WITH (UPDLOCK,HOLDLOCK)
           SET quantity_on_hand=quantity_on_hand+@quantity,last_movement_at_utc=SYSUTCDATETIME(),
               @balance=quantity_on_hand+@quantity
         WHERE inventory_location_id=@inventory_location_id AND medicine_batch_id=@medicine_batch_id;
        IF @@ROWCOUNT=0
        BEGIN
            SET @balance=@quantity;
            INSERT dbo.inventory_balances
                (inventory_location_id,medicine_batch_id,quantity_on_hand,quantity_reserved,last_movement_at_utc)
            VALUES (@inventory_location_id,@medicine_batch_id,@quantity,0,SYSUTCDATETIME());
        END;

        INSERT dbo.inventory_movements
            (inventory_location_id,medicine_batch_id,movement_type,quantity_delta,balance_after,
             unit_cost,reference_type,reason,performed_by_user_id,request_id)
        VALUES
            (@inventory_location_id,@medicine_batch_id,'RECEIPT',@quantity,@balance,
             @unit_cost,'GOODS_RECEIPT',@reason,@actor_user_id,
             TRY_CONVERT(uniqueidentifier,SESSION_CONTEXT(N'request_id')));
        SET @inventory_movement_id=SCOPE_IDENTITY();
        DECLARE @entity_id varchar(100)=CONVERT(varchar(100),@inventory_movement_id);
        EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'STOCK_RECEIVED',
             'INVENTORY_MOVEMENT',@entity_id;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_expire_prescription_if_due
    @prescription_id bigint,
    @is_expired bit OUTPUT,
    @transitioned bit OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    SET @is_expired=0;
    SET @transitioned=0;

    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @branch_id bigint,@status varchar(30),@valid_until date,
                @business_date date,@prescription_public_id uniqueidentifier;
        SELECT @branch_id=branch_id,@status=status,@valid_until=valid_until,
               @prescription_public_id=public_id
        FROM dbo.prescriptions WITH (UPDLOCK,HOLDLOCK)
        WHERE prescription_id=@prescription_id;
        IF @status IS NULL
        BEGIN
            COMMIT TRANSACTION;
            RETURN;
        END;
        IF @status='EXPIRED'
        BEGIN
            SET @is_expired=1;
            COMMIT TRANSACTION;
            RETURN;
        END;
        IF @status NOT IN ('ISSUED','PARTIALLY_DISPENSED')
        BEGIN
            COMMIT TRANSACTION;
            RETURN;
        END;
        EXEC dbo.sp_get_branch_business_date @branch_id,NULL,@business_date OUTPUT;
        IF @valid_until>=@business_date
        BEGIN
            COMMIT TRANSACTION;
            RETURN;
        END;

        UPDATE dbo.prescriptions
           SET status='EXPIRED',updated_at_utc=SYSUTCDATETIME()
         WHERE prescription_id=@prescription_id;
        INSERT dbo.outbox_events
            (aggregate_type,aggregate_id,event_type,payload_json,schema_version,producer,
             correlation_id,dedupe_key)
        VALUES
            ('PRESCRIPTION',CONVERT(varchar(36),@prescription_public_id),'PRESCRIPTION_EXPIRED',
             CONCAT(N'{"prescriptionPublicId":"',CONVERT(varchar(36),@prescription_public_id),N'"}'),
             1,'clinic-service',TRY_CONVERT(uniqueidentifier,SESSION_CONTEXT(N'request_id')),
             CONCAT('prescription-expired:',CONVERT(varchar(36),@prescription_public_id)));
        DECLARE @entity_id varchar(100)=CONVERT(varchar(36),@prescription_public_id);
        DECLARE @audit_json nvarchar(max)=CONCAT(N'{"validUntil":"',CONVERT(char(10),@valid_until,23),N'"}');
        EXEC dbo.sp_write_audit NULL,@branch_id,'PRESCRIPTION_EXPIRED',
             'PRESCRIPTION',@entity_id,NULL,@audit_json;
        SET @is_expired=1;
        SET @transitioned=1;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_expire_due_prescriptions_system
    @request_id uniqueidentifier=NULL,
    @batch_size int=500,
    @expired_count int OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF IS_MEMBER(N'clinic_job_executor')<>1 AND IS_SRVROLEMEMBER(N'sysadmin')<>1
        THROW 53349,N'Chỉ Scheduler Worker được chạy tác vụ hết hạn đơn thuốc.',1;
    IF @batch_size IS NULL OR @batch_size NOT BETWEEN 1 AND 1000
        THROW 53350,N'Kích thước lô hết hạn đơn thuốc không hợp lệ.',1;
    SET @expired_count=0;

    DECLARE @lock_result int,@prescription_id bigint,@is_expired bit,@transitioned bit;
    BEGIN TRY
        IF @request_id IS NOT NULL
            EXEC sys.sp_set_session_context @key=N'request_id',@value=@request_id;
        EXEC @lock_result=sys.sp_getapplock @Resource=N'prescription-expiry-scheduler',
            @LockMode='Exclusive',@LockOwner='Session',@LockTimeout=5000;
        IF @lock_result<0 THROW 53351,N'Không lấy được khóa hết hạn đơn thuốc.',1;

        DECLARE @due TABLE(row_no int IDENTITY(1,1) NOT NULL,prescription_id bigint NOT NULL);
        INSERT @due(prescription_id)
        SELECT TOP (@batch_size) p.prescription_id
        FROM dbo.prescriptions p WITH (READPAST)
        JOIN dbo.branches b ON b.branch_id=p.branch_id
        WHERE p.status IN ('ISSUED','PARTIALLY_DISPENSED')
          AND p.valid_until<CONVERT(date,(SYSUTCDATETIME() AT TIME ZONE 'UTC') AT TIME ZONE b.timezone_name)
        ORDER BY p.valid_until,p.prescription_id;

        DECLARE @row_no int=1,@row_count int=(SELECT COUNT(*) FROM @due);
        WHILE @row_no<=@row_count
        BEGIN
            SELECT @prescription_id=prescription_id FROM @due WHERE row_no=@row_no;
            SET @is_expired=0;
            SET @transitioned=0;
            EXEC dbo.sp_expire_prescription_if_due @prescription_id=@prescription_id,
                @is_expired=@is_expired OUTPUT,@transitioned=@transitioned OUTPUT;
            IF @transitioned=1 SET @expired_count+=1;
            SET @row_no+=1;
        END;
        EXEC sys.sp_releaseapplock @Resource=N'prescription-expiry-scheduler',@LockOwner='Session';
        EXEC sys.sp_set_session_context @key=N'request_id',@value=NULL;
    END TRY
    BEGIN CATCH
        IF @lock_result>=0
            EXEC sys.sp_releaseapplock @Resource=N'prescription-expiry-scheduler',@LockOwner='Session';
        EXEC sys.sp_set_session_context @key=N'request_id',@value=NULL;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_open_dispensation
    @actor_user_id bigint,
    @prescription_id bigint,
    @inventory_location_id bigint,
    @dispensation_id bigint OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @branch_id bigint,@billing_encounter_id bigint;
    SELECT @branch_id=branch_id,@billing_encounter_id=encounter_id
    FROM dbo.prescriptions WHERE prescription_id=@prescription_id;
    EXEC dbo.sp_assert_permission @actor_user_id,'PHARMACY_DISPENSE',@branch_id;

    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @billing_lock_result int,
                @billing_lock_resource nvarchar(255)=CONCAT(N'encounter-billing:',@billing_encounter_id);
        EXEC @billing_lock_result=sys.sp_getapplock @Resource=@billing_lock_resource,
             @LockMode='Exclusive',@LockOwner='Transaction',@LockTimeout=10000;
        IF @billing_lock_result<0 THROW 53355,N'Không thể khóa nguồn tính tiền của lượt khám.',1;
        IF EXISTS (SELECT 1 FROM dbo.invoices WITH (UPDLOCK,HOLDLOCK)
                   WHERE encounter_id=@billing_encounter_id AND is_active_invoice=1 AND status<>'DRAFT')
            THROW 53354,N'Hóa đơn đã phát hành; không thể mở thêm phiên cấp thuốc.',1;

        DECLARE @status varchar(30),@valid_until date,@business_date date;
        SELECT @status=status,@valid_until=valid_until
        FROM dbo.prescriptions WITH (UPDLOCK,HOLDLOCK) WHERE prescription_id=@prescription_id;
        IF @status NOT IN ('ISSUED','PARTIALLY_DISPENSED')
            THROW 53320,N'Đơn thuốc không ở trạng thái có thể cấp.',1;
        EXEC dbo.sp_get_branch_business_date @branch_id,NULL,@business_date OUTPUT;
        IF @valid_until<@business_date THROW 53321,N'Đơn thuốc đã hết hạn.',1;
        IF NOT EXISTS (SELECT 1 FROM dbo.inventory_locations WHERE inventory_location_id=@inventory_location_id
                       AND branch_id=@branch_id AND is_active=1 AND is_dispensing=1)
            THROW 53322,N'Quầy cấp thuốc không hợp lệ hoặc khác chi nhánh.',1;
        IF EXISTS (SELECT 1 FROM dbo.dispensations WITH (UPDLOCK,HOLDLOCK)
                   WHERE prescription_id=@prescription_id AND status='DRAFT')
            THROW 53323,N'Đơn thuốc đang có một phiên cấp phát mở.',1;

        DECLARE @dispensation_code varchar(40);
        EXEC dbo.sp_next_document_number @branch_id,'DISPENSATION',@business_date,'CP',@dispensation_code OUTPUT;
        INSERT dbo.dispensations
            (dispensation_code,prescription_id,branch_id,inventory_location_id,status,dispensed_by_user_id)
        VALUES
            (@dispensation_code,@prescription_id,@branch_id,@inventory_location_id,'DRAFT',@actor_user_id);
        SET @dispensation_id=SCOPE_IDENTITY();
        DECLARE @entity_id varchar(100)=CONVERT(varchar(100),@dispensation_id);
        EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'DISPENSATION_OPENED',
             'DISPENSATION',@entity_id;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_dispense_prescription_item
    @actor_user_id bigint,
    @dispensation_id bigint,
    @prescription_item_id bigint,
    @medicine_batch_id bigint,
    @quantity decimal(18,3),
    @dispensation_item_id bigint OUTPUT,
    @allergy_override_reason nvarchar(500)=NULL,
    @allergy_override_by_user_id bigint=NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF @quantity<=0 THROW 53324,N'Số lượng cấp phải lớn hơn 0.',1;
    DECLARE @branch_id bigint,@billing_encounter_id bigint;
    SELECT @branch_id=d.branch_id,@billing_encounter_id=p.encounter_id
    FROM dbo.dispensations d
    JOIN dbo.prescriptions p ON p.prescription_id=d.prescription_id
    WHERE d.dispensation_id=@dispensation_id;
    EXEC dbo.sp_assert_permission @actor_user_id,'PHARMACY_DISPENSE',@branch_id;

    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @billing_lock_result int,
                @billing_lock_resource nvarchar(255)=CONCAT(N'encounter-billing:',@billing_encounter_id);
        EXEC @billing_lock_result=sys.sp_getapplock @Resource=@billing_lock_resource,
             @LockMode='Exclusive',@LockOwner='Transaction',@LockTimeout=10000;
        IF @billing_lock_result<0 THROW 53355,N'Không thể khóa nguồn tính tiền của lượt khám.',1;
        IF EXISTS (SELECT 1 FROM dbo.invoices WITH (UPDLOCK,HOLDLOCK)
                   WHERE encounter_id=@billing_encounter_id AND is_active_invoice=1 AND status<>'DRAFT')
            THROW 53354,N'Hóa đơn đã phát hành; không thể cấp thêm thuốc.',1;

        DECLARE @prescription_id bigint,@location_id bigint,@disp_status varchar(20),
                @rx_status varchar(30),@valid_until date,@business_date date,
                @medicine_id bigint,@prescribed decimal(18,3),@dispensed decimal(18,3),
                @batch_medicine_id bigint,@batch_status varchar(20),@expiry date,
                @unit_price decimal(19,2),@available decimal(18,3);
        SELECT @prescription_id=prescription_id,@location_id=inventory_location_id,@disp_status=status
        FROM dbo.dispensations WITH (UPDLOCK,HOLDLOCK) WHERE dispensation_id=@dispensation_id;
        IF @disp_status<>'DRAFT' THROW 53325,N'Phiên cấp phát không ở trạng thái DRAFT.',1;
        SELECT @rx_status=status,@valid_until=valid_until
        FROM dbo.prescriptions WITH (UPDLOCK,HOLDLOCK) WHERE prescription_id=@prescription_id;
        IF @rx_status NOT IN ('ISSUED','PARTIALLY_DISPENSED')
            THROW 53326,N'Đơn thuốc không còn cho phép cấp.',1;
        SELECT @medicine_id=medicine_id,@prescribed=prescribed_quantity,@dispensed=dispensed_quantity
        FROM dbo.prescription_items WITH (UPDLOCK,HOLDLOCK)
        WHERE prescription_item_id=@prescription_item_id AND prescription_id=@prescription_id;
        IF @medicine_id IS NULL THROW 53327,N'Dòng kê thuốc không thuộc đơn.',1;
        IF @dispensed+@quantity>@prescribed THROW 53328,N'Số lượng cấp vượt số lượng còn lại.',1;
        SELECT @batch_medicine_id=medicine_id,@batch_status=status,@expiry=expiry_date,@unit_price=sale_price
        FROM dbo.medicine_batches WITH (UPDLOCK,HOLDLOCK) WHERE medicine_batch_id=@medicine_batch_id;
        IF @batch_medicine_id<>@medicine_id OR @batch_status<>'AVAILABLE'
            THROW 53329,N'Lô không đúng thuốc hoặc không khả dụng.',1;
        EXEC dbo.sp_get_branch_business_date @branch_id,NULL,@business_date OUTPUT;
        IF @valid_until<@business_date THROW 53330,N'Đơn thuốc đã hết hạn.',1;
        IF @expiry<=@business_date THROW 53331,N'Lô thuốc đã hết hạn hoặc hết hạn trong ngày.',1;

        SELECT @available=available_quantity
        FROM dbo.inventory_balances WITH (UPDLOCK,HOLDLOCK)
        WHERE inventory_location_id=@location_id AND medicine_batch_id=@medicine_batch_id;
        IF COALESCE(@available,0)<@quantity THROW 53332,N'Tồn khả dụng không đủ.',1;
        IF EXISTS
        (
            SELECT 1
            FROM dbo.inventory_balances ib
            JOIN dbo.medicine_batches mb ON mb.medicine_batch_id=ib.medicine_batch_id
            WHERE ib.inventory_location_id=@location_id AND mb.medicine_id=@medicine_id
              AND mb.status='AVAILABLE' AND mb.expiry_date>@business_date
              AND ib.available_quantity>0 AND mb.expiry_date<@expiry
        ) THROW 53333,N'Vi phạm FEFO: còn lô có hạn dùng sớm hơn.',1;

        UPDATE dbo.inventory_balances
           SET quantity_on_hand=quantity_on_hand-@quantity,last_movement_at_utc=SYSUTCDATETIME()
         WHERE inventory_location_id=@location_id AND medicine_batch_id=@medicine_batch_id
           AND quantity_on_hand-quantity_reserved>=@quantity;
        IF @@ROWCOUNT=0 THROW 53334,N'Tồn kho vừa thay đổi; không đủ để cấp.',1;

        INSERT dbo.dispensation_items
            (dispensation_id,prescription_item_id,medicine_batch_id,quantity,unit_price_snapshot,
             allergy_override_reason,allergy_override_by_user_id)
        VALUES
            (@dispensation_id,@prescription_item_id,@medicine_batch_id,@quantity,@unit_price,
             @allergy_override_reason,@allergy_override_by_user_id);
        SET @dispensation_item_id=SCOPE_IDENTITY();
        DECLARE @balance_after decimal(18,3);
        SELECT @balance_after=quantity_on_hand FROM dbo.inventory_balances
        WHERE inventory_location_id=@location_id AND medicine_batch_id=@medicine_batch_id;
        INSERT dbo.inventory_movements
            (inventory_location_id,medicine_batch_id,movement_type,quantity_delta,balance_after,
             unit_cost,reference_type,reference_id,dispensation_item_id,performed_by_user_id,request_id)
        VALUES
            (@location_id,@medicine_batch_id,'DISPENSE',-@quantity,@balance_after,
             @unit_price,'DISPENSATION',@dispensation_id,@dispensation_item_id,@actor_user_id,
             TRY_CONVERT(uniqueidentifier,SESSION_CONTEXT(N'request_id')));
        UPDATE dbo.prescription_items SET dispensed_quantity=dispensed_quantity+@quantity
        WHERE prescription_item_id=@prescription_item_id;
        UPDATE dbo.prescriptions SET status='PARTIALLY_DISPENSED',updated_at_utc=SYSUTCDATETIME()
        WHERE prescription_id=@prescription_id AND status='ISSUED';

        DECLARE @entity_id varchar(100)=CONVERT(varchar(100),@dispensation_item_id);
        DECLARE @audit_json nvarchar(max)=CONCAT(N'{"quantity":',@quantity,N',"batch_id":',@medicine_batch_id,N'}');
        EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'MEDICINE_DISPENSED',
             'DISPENSATION_ITEM',@entity_id,NULL,@audit_json;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_complete_dispensation
    @actor_user_id bigint,
    @dispensation_id bigint
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @branch_id bigint,@billing_encounter_id bigint;
    SELECT @branch_id=d.branch_id,@billing_encounter_id=p.encounter_id
    FROM dbo.dispensations d
    JOIN dbo.prescriptions p ON p.prescription_id=d.prescription_id
    WHERE d.dispensation_id=@dispensation_id;
    EXEC dbo.sp_assert_permission @actor_user_id,'PHARMACY_DISPENSE',@branch_id;

    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @billing_lock_result int,
                @billing_lock_resource nvarchar(255)=CONCAT(N'encounter-billing:',@billing_encounter_id);
        EXEC @billing_lock_result=sys.sp_getapplock @Resource=@billing_lock_resource,
             @LockMode='Exclusive',@LockOwner='Transaction',@LockTimeout=10000;
        IF @billing_lock_result<0 THROW 53355,N'Không thể khóa nguồn tính tiền của lượt khám.',1;

        DECLARE @prescription_id bigint,@status varchar(20),@prescription_status varchar(30);
        SELECT @prescription_id=prescription_id,@status=status
        FROM dbo.dispensations WITH (UPDLOCK,HOLDLOCK) WHERE dispensation_id=@dispensation_id;
        IF @status='COMPLETED' BEGIN COMMIT TRANSACTION; RETURN; END;
        IF @status<>'DRAFT' THROW 53335,N'Phiên cấp phát không thể hoàn tất.',1;
        SELECT @prescription_status=status FROM dbo.prescriptions WITH (UPDLOCK,HOLDLOCK)
        WHERE prescription_id=@prescription_id;
        IF @prescription_status='EXPIRED' THROW 53321,N'Đơn thuốc đã hết hạn.',1;
        IF NOT EXISTS
        (
            SELECT 1 FROM dbo.dispensation_items di
            WHERE di.dispensation_id=@dispensation_id
              AND NOT EXISTS (SELECT 1 FROM dbo.dispensation_item_reversals r
                              WHERE r.dispensation_item_id=di.dispensation_item_id)
        ) THROW 53336,N'Phiên cấp phát không có dòng thuốc còn hiệu lực.',1;

        UPDATE dbo.dispensations SET status='COMPLETED',completed_at_utc=SYSUTCDATETIME()
        WHERE dispensation_id=@dispensation_id;
        IF NOT EXISTS (SELECT 1 FROM dbo.prescription_items
                       WHERE prescription_id=@prescription_id AND dispensed_quantity<prescribed_quantity)
            UPDATE dbo.prescriptions SET status='DISPENSED',updated_at_utc=SYSUTCDATETIME()
            WHERE prescription_id=@prescription_id AND status<>'EXPIRED';
        ELSE
            UPDATE dbo.prescriptions SET status='PARTIALLY_DISPENSED',updated_at_utc=SYSUTCDATETIME()
            WHERE prescription_id=@prescription_id AND status<>'EXPIRED';

        DECLARE @entity_id varchar(100)=CONVERT(varchar(100),@dispensation_id);
        EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'DISPENSATION_COMPLETED',
             'DISPENSATION',@entity_id;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_reverse_dispensation_item
    @actor_user_id bigint,
    @dispensation_item_id bigint,
    @return_location_id bigint,
    @disposition varchar(20),
    @reason nvarchar(500),
    @sellable_inspection_confirmed bit=0,
    @reversal_movement_id bigint OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF @disposition NOT IN ('SELLABLE','QUARANTINE','DESTROY')
        THROW 53337,N'Phân loại hàng trả không hợp lệ.',1;
    IF NULLIF(LTRIM(RTRIM(@reason)),N'') IS NULL THROW 53338,N'Bắt buộc nhập lý do đảo cấp phát.',1;
    IF @disposition='SELLABLE' AND COALESCE(@sellable_inspection_confirmed,0)<>1
        THROW 53352,N'Hoàn về kho bán yêu cầu xác nhận kiểm tra chất lượng hàng trả.',1;
    IF @disposition<>'SELLABLE' AND COALESCE(@sellable_inspection_confirmed,0)<>0
        THROW 53352,N'Xác nhận kiểm tra kho bán chỉ hợp lệ với phân loại SELLABLE.',1;

    DECLARE @branch_id bigint,@billing_encounter_id bigint;
    SELECT @branch_id=d.branch_id,@billing_encounter_id=p.encounter_id
    FROM dbo.dispensation_items di
    JOIN dbo.dispensations d ON d.dispensation_id=di.dispensation_id
    JOIN dbo.prescriptions p ON p.prescription_id=d.prescription_id
    WHERE di.dispensation_item_id=@dispensation_item_id;
    EXEC dbo.sp_assert_permission @actor_user_id,'PHARMACY_DISPENSE',@branch_id;

    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @billing_lock_result int,
                @billing_lock_resource nvarchar(255)=CONCAT(N'encounter-billing:',@billing_encounter_id);
        EXEC @billing_lock_result=sys.sp_getapplock @Resource=@billing_lock_resource,
             @LockMode='Exclusive',@LockOwner='Transaction',@LockTimeout=10000;
        IF @billing_lock_result<0 THROW 53355,N'Không thể khóa nguồn tính tiền của lượt khám.',1;

        DECLARE @dispensation_id bigint,@prescription_item_id bigint,@batch_id bigint,
                @quantity decimal(18,3),@prescription_id bigint,@source_movement_id bigint,
                @batch_status varchar(20),@batch_expiry date,@business_date date;
        SELECT @dispensation_id=di.dispensation_id,@prescription_item_id=di.prescription_item_id,
               @batch_id=di.medicine_batch_id,@quantity=di.quantity,@prescription_id=d.prescription_id
        FROM dbo.dispensation_items di WITH (UPDLOCK,HOLDLOCK)
        JOIN dbo.dispensations d ON d.dispensation_id=di.dispensation_id
        WHERE di.dispensation_item_id=@dispensation_item_id;
        IF @dispensation_id IS NULL THROW 53339,N'Dòng cấp phát không tồn tại.',1;
        IF EXISTS (SELECT 1 FROM dbo.dispensation_item_reversals WITH (UPDLOCK,HOLDLOCK)
                   WHERE dispensation_item_id=@dispensation_item_id)
            THROW 53340,N'Dòng cấp phát đã được đảo.',1;
        SELECT @source_movement_id=inventory_movement_id
        FROM dbo.inventory_movements WITH (UPDLOCK,HOLDLOCK)
        WHERE dispensation_item_id=@dispensation_item_id AND movement_type='DISPENSE';
        IF @source_movement_id IS NULL THROW 53341,N'Không tìm thấy bút toán cấp thuốc gốc.',1;
        SELECT @batch_status=status,@batch_expiry=expiry_date
        FROM dbo.medicine_batches WITH (UPDLOCK,HOLDLOCK) WHERE medicine_batch_id=@batch_id;
        EXEC dbo.sp_get_branch_business_date @branch_id,NULL,@business_date OUTPUT;
        IF @disposition='SELLABLE' AND (@batch_status<>'AVAILABLE' OR @batch_expiry<=@business_date)
            THROW 53353,N'Lô không còn đủ điều kiện bán; hàng trả phải vào khu cách ly.',1;
        IF NOT EXISTS (SELECT 1 FROM dbo.inventory_locations WHERE inventory_location_id=@return_location_id
                       AND branch_id=@branch_id AND is_active=1
                       AND ((@disposition='QUARANTINE' AND location_type='QUARANTINE')
                            OR (@disposition='SELLABLE' AND location_type<>'QUARANTINE')
                            OR @disposition='DESTROY'))
            THROW 53342,N'Vị trí nhận hàng trả không phù hợp chi nhánh/phân loại.',1;
        IF @disposition='DESTROY'
            THROW 53343,N'Hàng tiêu hủy không nhập lại tồn; hãy dùng quy trình hủy có chứng từ riêng.',1;
        IF EXISTS
        (
            SELECT 1 FROM dbo.invoice_items ii JOIN dbo.invoices i ON i.invoice_id=ii.invoice_id
            WHERE ii.dispensation_item_id=@dispensation_item_id AND i.status<>'DRAFT'
        ) THROW 53344,N'Không thể đảo vì dòng thuốc nằm trên hóa đơn đã phát hành.',1;

        DECLARE @balance_after decimal(18,3);
        UPDATE dbo.inventory_balances WITH (UPDLOCK,HOLDLOCK)
           SET quantity_on_hand=quantity_on_hand+@quantity,last_movement_at_utc=SYSUTCDATETIME(),
               @balance_after=quantity_on_hand+@quantity
         WHERE inventory_location_id=@return_location_id AND medicine_batch_id=@batch_id;
        IF @@ROWCOUNT=0
        BEGIN
            SET @balance_after=@quantity;
            INSERT dbo.inventory_balances
                (inventory_location_id,medicine_batch_id,quantity_on_hand,quantity_reserved,last_movement_at_utc)
            VALUES (@return_location_id,@batch_id,@quantity,0,SYSUTCDATETIME());
        END;
        INSERT dbo.inventory_movements
            (inventory_location_id,medicine_batch_id,movement_type,quantity_delta,balance_after,
             reference_type,reference_id,reverses_movement_id,reason,performed_by_user_id,request_id)
        VALUES
            (@return_location_id,@batch_id,'REVERSAL',@quantity,@balance_after,
             'DISPENSATION_REVERSAL',@dispensation_item_id,@source_movement_id,@reason,@actor_user_id,
             TRY_CONVERT(uniqueidentifier,SESSION_CONTEXT(N'request_id')));
        SET @reversal_movement_id=SCOPE_IDENTITY();
        INSERT dbo.dispensation_item_reversals
            (dispensation_item_id,reversal_movement_id,return_location_id,disposition,reason,
             sellable_inspection_confirmed,reversed_by_user_id)
        VALUES
            (@dispensation_item_id,@reversal_movement_id,@return_location_id,@disposition,@reason,
             @sellable_inspection_confirmed,@actor_user_id);
        UPDATE dbo.prescription_items SET dispensed_quantity=dispensed_quantity-@quantity
        WHERE prescription_item_id=@prescription_item_id AND dispensed_quantity>=@quantity;
        IF @@ROWCOUNT=0 THROW 53345,N'Lượng đã cấp không đủ để đảo; dữ liệu cần đối soát.',1;
        DELETE ii FROM dbo.invoice_items ii JOIN dbo.invoices i ON i.invoice_id=ii.invoice_id
        WHERE ii.dispensation_item_id=@dispensation_item_id AND i.status='DRAFT';
        IF NOT EXISTS (SELECT 1 FROM dbo.prescription_items
                       WHERE prescription_id=@prescription_id AND dispensed_quantity>0)
            UPDATE dbo.prescriptions SET status='ISSUED',updated_at_utc=SYSUTCDATETIME()
            WHERE prescription_id=@prescription_id AND status<>'EXPIRED';
        ELSE IF EXISTS (SELECT 1 FROM dbo.prescription_items
                        WHERE prescription_id=@prescription_id AND dispensed_quantity<prescribed_quantity)
            UPDATE dbo.prescriptions SET status='PARTIALLY_DISPENSED',updated_at_utc=SYSUTCDATETIME()
            WHERE prescription_id=@prescription_id AND status<>'EXPIRED';

        DECLARE @entity_id varchar(100)=CONVERT(varchar(100),@dispensation_item_id);
        DECLARE @audit_json nvarchar(max)=CONCAT(N'{"reversal_movement_id":',@reversal_movement_id,
                                                 N',"disposition":"',@disposition,
                                                 N'","sellableInspectionConfirmed":',
                                                 CASE WHEN @sellable_inspection_confirmed=1 THEN N'true' ELSE N'false' END,N'}');
        EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'DISPENSATION_ITEM_REVERSED',
             'DISPENSATION_ITEM',@entity_id,NULL,@audit_json;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_cancel_dispensation
    @actor_user_id bigint,
    @dispensation_id bigint,
    @reason nvarchar(500)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF NULLIF(LTRIM(RTRIM(@reason)),N'') IS NULL
        THROW 53346,N'Bắt buộc nhập lý do hủy phiên cấp phát.',1;
    DECLARE @branch_id bigint,@billing_encounter_id bigint;
    SELECT @branch_id=d.branch_id,@billing_encounter_id=p.encounter_id
    FROM dbo.dispensations d
    JOIN dbo.prescriptions p ON p.prescription_id=d.prescription_id
    WHERE d.dispensation_id=@dispensation_id;
    EXEC dbo.sp_assert_permission @actor_user_id,'PHARMACY_DISPENSE',@branch_id;

    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @billing_lock_result int,
                @billing_lock_resource nvarchar(255)=CONCAT(N'encounter-billing:',@billing_encounter_id);
        EXEC @billing_lock_result=sys.sp_getapplock @Resource=@billing_lock_resource,
             @LockMode='Exclusive',@LockOwner='Transaction',@LockTimeout=10000;
        IF @billing_lock_result<0 THROW 53355,N'Không thể khóa nguồn tính tiền của lượt khám.',1;

        IF EXISTS
        (
            SELECT 1 FROM dbo.dispensation_items di
            WHERE di.dispensation_id=@dispensation_id
              AND NOT EXISTS (SELECT 1 FROM dbo.dispensation_item_reversals r
                              WHERE r.dispensation_item_id=di.dispensation_item_id)
        )
            THROW 53347,N'Phải đảo toàn bộ dòng thuốc trước khi hủy phiên cấp phát.',1;
        UPDATE dbo.dispensations WITH (UPDLOCK,HOLDLOCK)
           SET status='CANCELLED',cancelled_at_utc=SYSUTCDATETIME(),notes=@reason
         WHERE dispensation_id=@dispensation_id AND status='DRAFT';
        IF @@ROWCOUNT=0 THROW 53348,N'Chỉ hủy phiên cấp phát DRAFT.',1;

        DECLARE @entity_id varchar(100)=CONVERT(varchar(100),@dispensation_id);
        EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'DISPENSATION_CANCELLED',
             'DISPENSATION',@entity_id;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

/* Slice 12: public pharmacy boundary. Bigint commands above are internal only. */
CREATE OR ALTER PROCEDURE dbo.sp_clinic_pharmacy_branches @actor_user_id bigint
AS
BEGIN
    SET NOCOUNT ON;
    EXEC dbo.sp_assert_actor @actor_user_id;
    SELECT DISTINCT CONVERT(varchar(36),b.public_id) AS publicId,b.branch_code AS code,
           b.branch_name AS name,b.timezone_name AS timezoneName
    FROM dbo.branches b JOIN dbo.v_clinic_principal_v1 p ON p.user_id=@actor_user_id
    WHERE b.is_active=1 AND p.permission_code IN ('PRESCRIPTIONS_WRITE','PHARMACY_DISPENSE','INVENTORY_MANAGE')
      AND (p.role_branch_id IS NULL OR p.role_branch_id=b.branch_id)
    ORDER BY name;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_pharmacy_workspace
    @actor_user_id bigint,@branch_public_id uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @branch_id bigint=(SELECT branch_id FROM dbo.branches WHERE public_id=@branch_public_id AND is_active=1);
    IF @branch_id IS NULL THROW 53902,N'Chi nhánh không tồn tại.',1;
    EXEC dbo.sp_assert_actor @actor_user_id;
    IF NOT EXISTS (SELECT 1 FROM dbo.v_clinic_principal_v1 p WHERE p.user_id=@actor_user_id
       AND p.permission_code IN ('PRESCRIPTIONS_WRITE','PHARMACY_DISPENSE','INVENTORY_MANAGE')
       AND (p.role_branch_id IS NULL OR p.role_branch_id=@branch_id))
        THROW 51002,N'Không có quyền nhà thuốc tại chi nhánh.',1;
    DECLARE @can_dispense bit=0,@can_inventory bit=0,@doctor_id bigint;
    IF EXISTS (SELECT 1 FROM dbo.v_clinic_principal_v1 p WHERE p.user_id=@actor_user_id
       AND p.permission_code='PHARMACY_DISPENSE' AND (p.role_branch_id IS NULL OR p.role_branch_id=@branch_id))
       SET @can_dispense=1;
    IF EXISTS (SELECT 1 FROM dbo.v_clinic_principal_v1 p WHERE p.user_id=@actor_user_id
       AND p.permission_code='INVENTORY_MANAGE' AND (p.role_branch_id IS NULL OR p.role_branch_id=@branch_id))
       SET @can_inventory=1;
    SELECT @doctor_id=d.doctor_id FROM dbo.doctors d JOIN dbo.employees e ON e.employee_id=d.employee_id
    WHERE e.user_id=@actor_user_id;
    DECLARE @business_date date;
    EXEC dbo.sp_get_branch_business_date @branch_id,NULL,@business_date OUTPUT;

    SELECT CONVERT(varchar(36),l.public_id) AS publicId,l.location_code AS code,
           l.location_name AS name,l.location_type AS type,l.is_dispensing AS isDispensing
    FROM dbo.inventory_locations l WHERE l.branch_id=@branch_id AND l.is_active=1
    ORDER BY l.is_dispensing DESC,l.location_name;
    SELECT TOP(300) CONVERT(varchar(36),m.public_id) AS publicId,m.medicine_code AS code,
           m.generic_name AS genericName,m.brand_name AS brandName,m.active_ingredient AS activeIngredient,
           m.strength,m.dosage_form AS dosageForm,m.route,m.base_unit AS baseUnit,
           CONVERT(varchar(30),m.current_sale_price) AS salePrice,m.is_active AS isActive,
           JSON_QUERY(COALESCE((SELECT a.canonical_name AS allergenName
               FROM dbo.medicine_allergens ma JOIN dbo.allergens a ON a.allergen_id=ma.allergen_id
               WHERE ma.medicine_id=m.medicine_id AND ma.is_active=1 AND a.is_active=1
               ORDER BY a.canonical_name FOR JSON PATH),N'[]')) AS allergensJson
    FROM dbo.medicines m WHERE m.is_active=1 ORDER BY m.generic_name,m.medicine_id;
    SELECT TOP(500) CONVERT(varchar(36),mb.public_id) AS publicId,
           CONVERT(varchar(36),m.public_id) AS medicinePublicId,
           CONVERT(varchar(36),l.public_id) AS locationPublicId,
           mb.batch_number AS batchNumber,mb.expiry_date AS expiryDate,mb.status,
           CONVERT(varchar(30),mb.sale_price) AS salePrice,
           CONVERT(varchar(30),COALESCE(ib.quantity_on_hand,0)) AS quantityOnHand,
           CONVERT(varchar(30),COALESCE(ib.available_quantity,0)) AS availableQuantity
    FROM dbo.medicine_batches mb
    JOIN dbo.medicines m ON m.medicine_id=mb.medicine_id
    CROSS JOIN dbo.inventory_locations l
    LEFT JOIN dbo.inventory_balances ib ON ib.medicine_batch_id=mb.medicine_batch_id
        AND ib.inventory_location_id=l.inventory_location_id
    WHERE l.branch_id=@branch_id AND l.is_active=1 AND (@can_dispense=1 OR @can_inventory=1)
      AND (ib.medicine_batch_id IS NOT NULL OR (mb.origin_branch_id=@branch_id
        AND l.inventory_location_id=(SELECT MIN(x.inventory_location_id) FROM dbo.inventory_locations x
            WHERE x.branch_id=@branch_id AND x.is_active=1)
        AND NOT EXISTS (SELECT 1 FROM dbo.inventory_balances ib2
            JOIN dbo.inventory_locations l2 ON l2.inventory_location_id=ib2.inventory_location_id
            WHERE ib2.medicine_batch_id=mb.medicine_batch_id AND l2.branch_id=@branch_id)))
    ORDER BY mb.expiry_date,mb.medicine_batch_id;
    SELECT TOP(150) CONVERT(varchar(36),p.public_id) AS publicId,p.prescription_code AS code,
           p.status,CONVERT(varchar(36),e.public_id) AS encounterPublicId,
           CONVERT(varchar(36),pat.public_id) AS patientPublicId,pat.patient_code AS patientCode,
           pat.full_name AS patientName,p.issued_at_utc AS issuedAtUtc,p.valid_until AS validUntil,
           COUNT(pi.prescription_item_id) AS itemCount
    FROM dbo.prescriptions p JOIN dbo.encounters e ON e.encounter_id=p.encounter_id
    JOIN dbo.patients pat ON pat.patient_id=p.patient_id
    LEFT JOIN dbo.prescription_items pi ON pi.prescription_id=p.prescription_id
    WHERE p.branch_id=@branch_id AND (@can_dispense=1 OR @can_inventory=1 OR p.doctor_id=@doctor_id)
    GROUP BY p.public_id,p.prescription_code,p.status,e.public_id,pat.public_id,pat.patient_code,
             pat.full_name,p.issued_at_utc,p.valid_until,p.created_at_utc
    ORDER BY p.created_at_utc DESC;
    SELECT CONVERT(varchar(36),m.public_id) AS medicinePublicId,m.generic_name AS medicineName,
           SUM(ib.available_quantity) AS availableQuantity,m.reorder_level AS reorderLevel
    FROM dbo.medicines m JOIN dbo.medicine_batches mb ON mb.medicine_id=m.medicine_id
    JOIN dbo.inventory_balances ib ON ib.medicine_batch_id=mb.medicine_batch_id
    JOIN dbo.inventory_locations l ON l.inventory_location_id=ib.inventory_location_id
    WHERE l.branch_id=@branch_id AND l.is_dispensing=1 AND l.is_active=1
      AND mb.status='AVAILABLE' AND mb.expiry_date>@business_date AND (@can_dispense=1 OR @can_inventory=1)
    GROUP BY m.public_id,m.generic_name,m.reorder_level
    HAVING SUM(ib.available_quantity)<=m.reorder_level;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_get_prescription
    @actor_user_id bigint,@prescription_public_id uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @prescription_id bigint,@branch_id bigint,@doctor_user_id bigint;
    SELECT @prescription_id=p.prescription_id,@branch_id=p.branch_id,@doctor_user_id=e.user_id
    FROM dbo.prescriptions p JOIN dbo.doctors d ON d.doctor_id=p.doctor_id
    JOIN dbo.employees e ON e.employee_id=d.employee_id WHERE p.public_id=@prescription_public_id;
    IF @prescription_id IS NULL THROW 53903,N'Đơn thuốc không tồn tại.',1;
    EXEC dbo.sp_assert_actor @actor_user_id;
    IF NOT EXISTS (SELECT 1 FROM dbo.v_clinic_principal_v1 q WHERE q.user_id=@actor_user_id
       AND (q.role_branch_id IS NULL OR q.role_branch_id=@branch_id)
       AND (q.permission_code='PHARMACY_DISPENSE' OR q.permission_code='INVENTORY_MANAGE'
            OR (q.permission_code='PRESCRIPTIONS_WRITE' AND @doctor_user_id=@actor_user_id)))
        THROW 51002,N'Không có quyền xem đơn thuốc này.',1;
    SELECT CONVERT(varchar(36),p.public_id) AS publicId,p.prescription_code AS code,p.status,
           CONVERT(varchar(36),e.public_id) AS encounterPublicId,CONVERT(varchar(36),pat.public_id) AS patientPublicId,
           pat.patient_code AS patientCode,pat.full_name AS patientName,
           pat.date_of_birth AS patientDateOfBirth,pat.gender AS patientGender,
           pat.phone AS patientPhone,pat.address_line AS patientAddressLine,
           pat.health_insurance_no AS patientHealthInsuranceNo,
           CONVERT(varchar(36),b.public_id) AS branchPublicId,b.branch_code AS branchCode,
           b.branch_name AS branchName,b.timezone_name AS timezoneName,
           b.medical_license_no AS branchMedicalLicenseNo,b.phone AS branchPhone,b.email AS branchEmail,
           b.address_line AS branchAddressLine,b.ward AS branchWard,b.district AS branchDistrict,
           b.province AS branchProvince,
           CONVERT(varchar(36),doc.public_id) AS prescriberPublicId,emp.full_name AS prescriberFullName,
           doc.medical_license_no AS prescriberMedicalLicenseNo,doc.academic_title AS prescriberAcademicTitle,
           p.issued_at_utc AS issuedAtUtc,p.valid_until AS validUntil,
           p.clinical_notes AS clinicalNotes,p.general_instructions AS generalInstructions,
           (SELECT COUNT(*) FROM dbo.prescription_items pi WHERE pi.prescription_id=p.prescription_id) AS itemCount
    FROM dbo.prescriptions p JOIN dbo.encounters e ON e.encounter_id=p.encounter_id
    JOIN dbo.patients pat ON pat.patient_id=p.patient_id
    JOIN dbo.branches b ON b.branch_id=p.branch_id
    JOIN dbo.doctors doc ON doc.doctor_id=p.doctor_id
    JOIN dbo.employees emp ON emp.employee_id=doc.employee_id
    WHERE p.prescription_id=@prescription_id;
    SELECT CONVERT(varchar(36),pi.public_id) AS publicId,CONVERT(varchar(36),m.public_id) AS medicinePublicId,
           pi.medicine_name_snapshot AS medicineName,pi.strength_snapshot AS strength,
           pi.dosage_form_snapshot AS dosageForm,pi.route_snapshot AS route,
           CONVERT(varchar(30),pi.prescribed_quantity) AS prescribedQuantity,
           CONVERT(varchar(30),pi.dispensed_quantity) AS dispensedQuantity,
           pi.dose,pi.frequency,pi.duration_days AS durationDays,
           pi.timing_instruction AS timingInstruction,pi.usage_instruction AS usageInstruction,
           pi.allergy_override_reason AS allergyOverrideReason,
           JSON_QUERY(COALESCE((SELECT a.canonical_name AS allergenName
               FROM dbo.medicine_allergens ma JOIN dbo.allergens a ON a.allergen_id=ma.allergen_id
               WHERE ma.medicine_id=pi.medicine_id AND ma.is_active=1 AND a.is_active=1
               ORDER BY a.canonical_name FOR JSON PATH),N'[]')) AS allergensJson
    FROM dbo.prescription_items pi JOIN dbo.medicines m ON m.medicine_id=pi.medicine_id
    WHERE pi.prescription_id=@prescription_id ORDER BY pi.sort_order,pi.prescription_item_id;
    SELECT CONVERT(varchar(36),d.public_id) AS publicId,d.dispensation_code AS code,d.status,
           CONVERT(varchar(36),l.public_id) AS locationPublicId,d.opened_at_utc AS openedAtUtc,
           d.completed_at_utc AS completedAtUtc
    FROM dbo.dispensations d JOIN dbo.inventory_locations l ON l.inventory_location_id=d.inventory_location_id
    WHERE d.prescription_id=@prescription_id ORDER BY d.opened_at_utc DESC;
    SELECT CONVERT(varchar(36),di.public_id) AS publicId,CONVERT(varchar(36),d.public_id) AS dispensationPublicId,
           CONVERT(varchar(36),pi.public_id) AS prescriptionItemPublicId,
           CONVERT(varchar(36),mb.public_id) AS batchPublicId,
           mb.batch_number AS batchNumber,CONVERT(varchar(30),di.quantity) AS quantity,
           CONVERT(varchar(30),di.unit_price_snapshot) AS unitPrice,
           di.dispensed_at_utc AS dispensedAtUtc,CONVERT(bit,CASE WHEN r.dispensation_item_id IS NULL THEN 0 ELSE 1 END) AS reversed,
           di.allergy_override_reason AS allergyOverrideReason
    FROM dbo.dispensation_items di JOIN dbo.dispensations d ON d.dispensation_id=di.dispensation_id
    JOIN dbo.prescription_items pi ON pi.prescription_item_id=di.prescription_item_id
    JOIN dbo.medicine_batches mb ON mb.medicine_batch_id=di.medicine_batch_id
    LEFT JOIN dbo.dispensation_item_reversals r ON r.dispensation_item_id=di.dispensation_item_id
    WHERE d.prescription_id=@prescription_id ORDER BY di.dispensed_at_utc DESC;
    SELECT a.allergen_name AS allergenName,a.severity,a.reaction
    FROM dbo.patient_allergies a
    JOIN dbo.v_patient_identity_members am ON am.patient_id=a.patient_id
    JOIN dbo.v_patient_identity_members pm ON pm.canonical_patient_id=am.canonical_patient_id
    JOIN dbo.prescriptions p ON p.patient_id=pm.patient_id
    WHERE p.prescription_id=@prescription_id AND a.is_active=1 AND a.allergy_type='DRUG';
    SELECT CONVERT(varchar(36),pi.public_id) AS prescriptionItemPublicId,
           CONVERT(varchar(36),m.public_id) AS medicinePublicId,
           pi.medicine_name_snapshot AS medicineName,a.canonical_name AS allergenName,
           pa.severity,pa.reaction,pi.allergy_override_reason AS prescribingOverrideReason
    FROM dbo.prescriptions p
    JOIN dbo.prescription_items pi ON pi.prescription_id=p.prescription_id
    JOIN dbo.medicines m ON m.medicine_id=pi.medicine_id
    JOIN dbo.medicine_allergens ma ON ma.medicine_id=m.medicine_id AND ma.is_active=1
    JOIN dbo.allergens a ON a.allergen_id=ma.allergen_id AND a.is_active=1
    JOIN dbo.v_patient_identity_members pm ON pm.patient_id=p.patient_id
    JOIN dbo.v_patient_identity_members am ON am.canonical_patient_id=pm.canonical_patient_id
    JOIN dbo.patient_allergies pa ON pa.patient_id=am.patient_id AND pa.is_active=1
      AND pa.allergy_type='DRUG'
      AND (pa.allergen_id=a.allergen_id OR (pa.allergen_id IS NULL AND TRIM(pa.allergen_name)=a.canonical_name))
    WHERE p.prescription_id=@prescription_id
    ORDER BY pi.sort_order,pi.prescription_item_id,
      CASE pa.severity WHEN 'SEVERE' THEN 0 WHEN 'MODERATE' THEN 1 WHEN 'MILD' THEN 2 ELSE 3 END,
      a.canonical_name;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_create_medicine
    @actor_user_id bigint,@code varchar(30),@generic_name nvarchar(250),
    @active_ingredient nvarchar(500),@strength nvarchar(100),@dosage_form nvarchar(100),
    @route nvarchar(100),@base_unit nvarchar(30),@sale_price decimal(19,2),
    @medicine_public_id uniqueidentifier OUTPUT,@allergen_names_json nvarchar(max)=NULL
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    EXEC dbo.sp_assert_permission @actor_user_id,'MASTER_DATA_MANAGE',NULL;
    IF NULLIF(TRIM(@code),'') IS NULL OR NULLIF(TRIM(@generic_name),N'') IS NULL
       OR NULLIF(TRIM(@active_ingredient),N'') IS NULL OR @sale_price<0
       THROW 53904,N'Danh mục thuốc không hợp lệ.',1;
    IF @allergen_names_json IS NOT NULL AND ISJSON(@allergen_names_json)<>1
       THROW 53904,N'Danh sách dị nguyên của thuốc không hợp lệ.',1;
    DECLARE @allergen_names table(canonical_name nvarchar(200) NOT NULL PRIMARY KEY);
    IF @allergen_names_json IS NOT NULL
    BEGIN
        IF EXISTS (SELECT 1 FROM OPENJSON(@allergen_names_json)
                   WHERE [type]<>1 OR LEN(TRIM(CONVERT(nvarchar(4000),[value]))) NOT BETWEEN 2 AND 200)
           THROW 53904,N'Mỗi dị nguyên phải là chuỗi từ 2 đến 200 ký tự.',1;
        INSERT @allergen_names(canonical_name)
        SELECT DISTINCT TRIM(CONVERT(nvarchar(200),[value])) FROM OPENJSON(@allergen_names_json);
    END;
    IF NOT EXISTS (SELECT 1 FROM @allergen_names)
    BEGIN
        IF LEN(TRIM(@active_ingredient))>200
           THROW 53904,N'Hoạt chất dài cần danh sách dị nguyên chuẩn hóa riêng.',1;
        INSERT @allergen_names(canonical_name) VALUES(TRIM(@active_ingredient));
    END;
    BEGIN TRY
        BEGIN TRANSACTION;
        INSERT dbo.medicines(medicine_code,generic_name,active_ingredient,strength,dosage_form,route,
            base_unit,current_sale_price)
        VALUES(@code,@generic_name,@active_ingredient,@strength,@dosage_form,@route,@base_unit,@sale_price);
        DECLARE @medicine_id bigint=SCOPE_IDENTITY();
        SELECT @medicine_public_id=public_id FROM dbo.medicines WHERE medicine_id=@medicine_id;
        INSERT dbo.allergens(canonical_name,allergen_type)
        SELECT names.canonical_name,'DRUG' FROM @allergen_names names
        WHERE NOT EXISTS (SELECT 1 FROM dbo.allergens a WITH (UPDLOCK,HOLDLOCK)
                          WHERE a.allergen_type='DRUG' AND a.canonical_name=names.canonical_name);
        INSERT dbo.medicine_allergens(medicine_id,allergen_id,created_by_user_id)
        SELECT @medicine_id,a.allergen_id,@actor_user_id
        FROM @allergen_names names JOIN dbo.allergens a
          ON a.allergen_type='DRUG' AND a.canonical_name=names.canonical_name;
        EXEC dbo.sp_write_audit @actor_user_id,NULL,'MEDICINE_CREATED','MEDICINE',@medicine_public_id;
        COMMIT TRANSACTION;
    END TRY BEGIN CATCH IF XACT_STATE()<>0 ROLLBACK TRANSACTION; THROW; END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_create_batch
    @actor_user_id bigint,@branch_public_id uniqueidentifier,@medicine_public_id uniqueidentifier,
    @batch_number nvarchar(80),@expiry_date date,@purchase_price decimal(19,2),
    @sale_price decimal(19,2),@batch_public_id uniqueidentifier OUTPUT
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    DECLARE @branch_id bigint=(SELECT branch_id FROM dbo.branches WHERE public_id=@branch_public_id AND is_active=1),
            @medicine_id bigint=(SELECT medicine_id FROM dbo.medicines WHERE public_id=@medicine_public_id AND is_active=1),
            @business_date date;
    IF @branch_id IS NULL OR @medicine_id IS NULL THROW 53905,N'Chi nhánh hoặc thuốc không tồn tại.',1;
    EXEC dbo.sp_assert_permission @actor_user_id,'INVENTORY_MANAGE',@branch_id;
    EXEC dbo.sp_get_branch_business_date @branch_id,NULL,@business_date OUTPUT;
    IF @expiry_date<=@business_date OR @purchase_price<0 OR @sale_price<0 OR NULLIF(TRIM(@batch_number),N'') IS NULL
       THROW 53906,N'Lô, giá hoặc hạn dùng không hợp lệ.',1;
    BEGIN TRY
        BEGIN TRANSACTION;
        INSERT dbo.medicine_batches(medicine_id,origin_branch_id,batch_number,expiry_date,purchase_price,sale_price)
        VALUES(@medicine_id,@branch_id,@batch_number,@expiry_date,@purchase_price,@sale_price);
        SELECT @batch_public_id=public_id FROM dbo.medicine_batches WHERE medicine_batch_id=SCOPE_IDENTITY();
        EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'MEDICINE_BATCH_CREATED','MEDICINE_BATCH',@batch_public_id;
        COMMIT TRANSACTION;
    END TRY BEGIN CATCH IF XACT_STATE()<>0 ROLLBACK TRANSACTION; THROW; END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_create_inventory_location
    @actor_user_id bigint,@branch_public_id uniqueidentifier,@code varchar(30),@name nvarchar(150),
    @type varchar(20),@is_dispensing bit,@location_public_id uniqueidentifier OUTPUT
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    DECLARE @branch_id bigint=(SELECT branch_id FROM dbo.branches WHERE public_id=@branch_public_id AND is_active=1);
    IF @branch_id IS NULL THROW 53902,N'Chi nhánh không tồn tại.',1;
    EXEC dbo.sp_assert_permission @actor_user_id,'INVENTORY_MANAGE',@branch_id;
    IF @type NOT IN ('WAREHOUSE','PHARMACY','CABINET','QUARANTINE') OR NULLIF(TRIM(@code),'') IS NULL
       OR NULLIF(TRIM(@name),N'') IS NULL OR (@is_dispensing=1 AND @type<>'PHARMACY')
       OR (@type='QUARANTINE' AND @is_dispensing=1)
       THROW 53918,N'Vị trí kho không hợp lệ.',1;
    BEGIN TRY
        BEGIN TRANSACTION;
        INSERT dbo.inventory_locations(branch_id,location_code,location_name,location_type,is_dispensing)
        VALUES(@branch_id,@code,@name,@type,@is_dispensing);
        SELECT @location_public_id=public_id FROM dbo.inventory_locations WHERE inventory_location_id=SCOPE_IDENTITY();
        EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'INVENTORY_LOCATION_CREATED',
            'INVENTORY_LOCATION',@location_public_id;
        COMMIT TRANSACTION;
    END TRY BEGIN CATCH IF XACT_STATE()<>0 ROLLBACK TRANSACTION; THROW; END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_create_prescription
    @actor_user_id bigint,@encounter_public_id uniqueidentifier,@valid_days smallint,
    @clinical_notes nvarchar(1000)=NULL,@general_instructions nvarchar(1000)=NULL,
    @prescription_public_id uniqueidentifier OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @encounter_id bigint=(SELECT encounter_id FROM dbo.encounters WHERE public_id=@encounter_public_id),@id bigint;
    IF @encounter_id IS NULL THROW 53907,N'Lượt khám không tồn tại.',1;
    EXEC dbo.sp_create_prescription @actor_user_id,@encounter_id,@valid_days,@clinical_notes,@general_instructions,@id OUTPUT;
    SELECT @prescription_public_id=public_id FROM dbo.prescriptions WHERE prescription_id=@id;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_add_prescription_item
    @actor_user_id bigint,@prescription_public_id uniqueidentifier,@medicine_public_id uniqueidentifier,
    @prescribed_quantity decimal(18,3),@dose nvarchar(100),@frequency nvarchar(100),
    @duration_days smallint=NULL,@timing_instruction nvarchar(200)=NULL,
    @usage_instruction nvarchar(1000),@sort_order smallint=0,
    @allergy_override_reason nvarchar(500)=NULL,@item_public_id uniqueidentifier OUTPUT
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    DECLARE @prescription_id bigint,@medicine_id bigint,@branch_id bigint,@patient_id bigint,
            @allergen nvarchar(200),@id bigint;
    SELECT @prescription_id=prescription_id,@branch_id=branch_id,@patient_id=patient_id
    FROM dbo.prescriptions WHERE public_id=@prescription_public_id;
    SELECT @medicine_id=medicine_id FROM dbo.medicines WHERE public_id=@medicine_public_id;
    IF @prescription_id IS NULL OR @medicine_id IS NULL THROW 53908,N'Đơn hoặc thuốc không tồn tại.',1;
    IF @prescribed_quantity<=0 OR NULLIF(TRIM(@dose),N'') IS NULL OR NULLIF(TRIM(@frequency),N'') IS NULL
       OR NULLIF(TRIM(@usage_instruction),N'') IS NULL THROW 53909,N'Dòng kê thuốc không hợp lệ.',1;
    SELECT TOP(1) @allergen=a.canonical_name
    FROM dbo.medicine_allergens ma
    JOIN dbo.allergens a ON a.allergen_id=ma.allergen_id AND a.is_active=1
    JOIN dbo.patient_allergies pa ON pa.patient_id IN
      (SELECT patient_id FROM dbo.v_patient_identity_members WHERE canonical_patient_id=
        (SELECT canonical_patient_id FROM dbo.v_patient_identity_members WHERE patient_id=@patient_id))
      AND pa.is_active=1
      AND pa.allergy_type='DRUG'
      AND (pa.allergen_id=a.allergen_id OR (pa.allergen_id IS NULL AND TRIM(pa.allergen_name)=a.canonical_name))
    WHERE ma.medicine_id=@medicine_id AND ma.is_active=1
    ORDER BY CASE pa.severity WHEN 'SEVERE' THEN 0 WHEN 'MODERATE' THEN 1 WHEN 'MILD' THEN 2 ELSE 3 END,
      a.canonical_name;
    IF @allergen IS NOT NULL AND LEN(TRIM(COALESCE(@allergy_override_reason,N'')))<10
       THROW 53910,N'Cảnh báo dị ứng hoạt chất; cần quyền override và lý do tối thiểu 10 ký tự.',1;
    IF @allergen IS NOT NULL
       EXEC dbo.sp_assert_permission @actor_user_id,'PRESCRIPTIONS_ALLERGY_OVERRIDE',@branch_id;
    BEGIN TRY
        BEGIN TRANSACTION;
        SET @allergen=NULL;
        SELECT TOP(1) @allergen=a.canonical_name
        FROM dbo.medicine_allergens ma
        JOIN dbo.allergens a ON a.allergen_id=ma.allergen_id AND a.is_active=1
        JOIN dbo.patient_allergies pa ON pa.patient_id IN
          (SELECT patient_id FROM dbo.v_patient_identity_members WHERE canonical_patient_id=
            (SELECT canonical_patient_id FROM dbo.v_patient_identity_members WHERE patient_id=@patient_id))
          AND pa.is_active=1
          AND pa.allergy_type='DRUG'
          AND (pa.allergen_id=a.allergen_id OR (pa.allergen_id IS NULL AND TRIM(pa.allergen_name)=a.canonical_name))
        WHERE ma.medicine_id=@medicine_id AND ma.is_active=1
        ORDER BY CASE pa.severity WHEN 'SEVERE' THEN 0 WHEN 'MODERATE' THEN 1 WHEN 'MILD' THEN 2 ELSE 3 END,
          a.canonical_name;
        IF @allergen IS NOT NULL AND LEN(TRIM(COALESCE(@allergy_override_reason,N'')))<10
           THROW 53910,N'Cảnh báo dị ứng hoạt chất; cần quyền override và lý do tối thiểu 10 ký tự.',1;
        IF @allergen IS NOT NULL
           EXEC dbo.sp_assert_permission @actor_user_id,'PRESCRIPTIONS_ALLERGY_OVERRIDE',@branch_id;
        EXEC dbo.sp_add_prescription_item @actor_user_id,@prescription_id,@medicine_id,@prescribed_quantity,
             @dose,@frequency,@duration_days,@timing_instruction,@usage_instruction,@sort_order,@id OUTPUT;
        SELECT @item_public_id=public_id FROM dbo.prescription_items WHERE prescription_item_id=@id;
        IF @allergen IS NOT NULL
        BEGIN
            UPDATE dbo.prescription_items
            SET allergy_override_reason=TRIM(@allergy_override_reason),allergy_override_by_user_id=@actor_user_id
            WHERE prescription_item_id=@id;
            DECLARE @audit_json nvarchar(max)=CONCAT(N'{"allergen":"',STRING_ESCAPE(@allergen,'json'),
                N'","reason":"',STRING_ESCAPE(@allergy_override_reason,'json'),N'"}');
            EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'PRESCRIPTION_ALLERGY_OVERRIDE',
                 'PRESCRIPTION_ITEM',@item_public_id,NULL,@audit_json;
        END;
        COMMIT TRANSACTION;
    END TRY BEGIN CATCH IF XACT_STATE()<>0 ROLLBACK TRANSACTION; THROW; END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_issue_prescription
    @actor_user_id bigint,@prescription_public_id uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @id bigint=(SELECT prescription_id FROM dbo.prescriptions WHERE public_id=@prescription_public_id);
    IF @id IS NULL THROW 53903,N'Đơn thuốc không tồn tại.',1;
    EXEC dbo.sp_issue_prescription @actor_user_id,@id;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_cancel_prescription
    @actor_user_id bigint,@prescription_public_id uniqueidentifier,@reason nvarchar(500)
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @id bigint=(SELECT prescription_id FROM dbo.prescriptions WHERE public_id=@prescription_public_id);
    IF @id IS NULL THROW 53903,N'Đơn thuốc không tồn tại.',1;
    EXEC dbo.sp_cancel_prescription @actor_user_id,@id,@reason;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_receive_stock
    @actor_user_id bigint,@location_public_id uniqueidentifier,@batch_public_id uniqueidentifier,
    @quantity decimal(18,3),@reason nvarchar(500)=NULL,@idempotency_key uniqueidentifier,
    @movement_public_id uniqueidentifier OUTPUT
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    DECLARE @location_id bigint,@batch_id bigint,@medicine_id bigint,@branch_id bigint,@origin_branch_id bigint,
            @id bigint,@lock_result int,
            @lock_resource nvarchar(255);
    SELECT @location_id=inventory_location_id,@branch_id=branch_id FROM dbo.inventory_locations
    WHERE public_id=@location_public_id;
    SELECT @batch_id=medicine_batch_id,@medicine_id=medicine_id,@origin_branch_id=origin_branch_id FROM dbo.medicine_batches
    WHERE public_id=@batch_public_id;
    IF @location_id IS NULL OR @batch_id IS NULL THROW 53911,N'Kho hoặc lô không tồn tại.',1;
    IF @idempotency_key IS NULL THROW 53921,N'Bắt buộc có Idempotency-Key.',1;
    IF @origin_branch_id IS NOT NULL AND @origin_branch_id<>@branch_id
       THROW 53922,N'Lô không thuộc chi nhánh nhập kho.',1;
    EXEC dbo.sp_assert_permission @actor_user_id,'INVENTORY_MANAGE',@branch_id;
    SET @lock_resource=CONCAT(N'pharmacy-stock:',@location_id,N':',@medicine_id);
    DECLARE @request_hash binary(32)=HASHBYTES('SHA2_256',CONCAT(@location_public_id,N'|',@batch_public_id,
        N'|',CONVERT(varchar(40),@quantity),N'|',COALESCE(@reason,N''))),
        @old_hash binary(32),@old_status varchar(20),@old_resource bigint;
    BEGIN TRY
        BEGIN TRANSACTION;
        SELECT @old_hash=request_hash,@old_status=status,@old_resource=resource_id
        FROM dbo.idempotency_requests WITH (UPDLOCK,HOLDLOCK)
        WHERE actor_user_id=@actor_user_id AND operation_code='RECEIVE_STOCK' AND idempotency_key=@idempotency_key;
        IF @old_hash IS NOT NULL
        BEGIN
            IF @old_hash<>@request_hash THROW 53919,N'Idempotency key đã dùng với dữ liệu khác.',1;
            IF @old_status<>'COMPLETED' THROW 53920,N'Phiếu nhập đang xử lý.',1;
            SELECT @movement_public_id=public_id FROM dbo.inventory_movements WHERE inventory_movement_id=@old_resource;
            COMMIT TRANSACTION; RETURN;
        END;
        INSERT dbo.idempotency_requests(actor_user_id,operation_code,idempotency_key,request_hash,status,expires_at_utc)
        VALUES(@actor_user_id,'RECEIVE_STOCK',@idempotency_key,@request_hash,'PROCESSING',DATEADD(DAY,30,SYSUTCDATETIME()));
        EXEC @lock_result=sys.sp_getapplock @Resource=@lock_resource,
            @LockMode='Exclusive',@LockOwner='Transaction',@LockTimeout=10000;
        IF @lock_result<0 THROW 53912,N'Không thể khóa tồn kho.',1;
        EXEC dbo.sp_receive_stock @actor_user_id,@location_id,@batch_id,@quantity,@reason,@id OUTPUT;
        SELECT @movement_public_id=public_id FROM dbo.inventory_movements WHERE inventory_movement_id=@id;
        UPDATE dbo.idempotency_requests SET status='COMPLETED',resource_type='INVENTORY_MOVEMENT',
            resource_id=@id,response_json=CONCAT(N'{"publicId":"',@movement_public_id,N'"}'),
            completed_at_utc=SYSUTCDATETIME()
        WHERE actor_user_id=@actor_user_id AND operation_code='RECEIVE_STOCK' AND idempotency_key=@idempotency_key;
        COMMIT TRANSACTION;
    END TRY BEGIN CATCH IF XACT_STATE()<>0 ROLLBACK TRANSACTION; THROW; END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_open_dispensation
    @actor_user_id bigint,@prescription_public_id uniqueidentifier,@location_public_id uniqueidentifier,
    @dispensation_public_id uniqueidentifier OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @prescription_id bigint,@branch_id bigint,
            @location_id bigint=(SELECT inventory_location_id FROM dbo.inventory_locations WHERE public_id=@location_public_id),
            @id bigint,@is_expired bit=0,@transitioned bit=0;
    SELECT @prescription_id=prescription_id,@branch_id=branch_id
    FROM dbo.prescriptions WHERE public_id=@prescription_public_id;
    IF @prescription_id IS NULL OR @location_id IS NULL THROW 53913,N'Đơn hoặc quầy không tồn tại.',1;
    EXEC dbo.sp_assert_permission @actor_user_id,'PHARMACY_DISPENSE',@branch_id;
    EXEC dbo.sp_expire_prescription_if_due @prescription_id=@prescription_id,
        @is_expired=@is_expired OUTPUT,@transitioned=@transitioned OUTPUT;
    IF @is_expired=1 THROW 53321,N'Đơn thuốc đã hết hạn.',1;
    BEGIN TRY
        EXEC dbo.sp_open_dispensation @actor_user_id,@prescription_id,@location_id,@id OUTPUT;
    END TRY
    BEGIN CATCH
        IF ERROR_NUMBER()=53321
            EXEC dbo.sp_expire_prescription_if_due @prescription_id=@prescription_id,
                @is_expired=@is_expired OUTPUT,@transitioned=@transitioned OUTPUT;
        THROW;
    END CATCH;
    SELECT @dispensation_public_id=public_id FROM dbo.dispensations WHERE dispensation_id=@id;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_dispense_item
    @actor_user_id bigint,@dispensation_public_id uniqueidentifier,
    @prescription_item_public_id uniqueidentifier,@batch_public_id uniqueidentifier,
    @quantity decimal(18,3),@idempotency_key uniqueidentifier,
    @dispensation_item_public_id uniqueidentifier OUTPUT,@allergy_override_reason nvarchar(500)=NULL
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    DECLARE @dispensation_id bigint,@prescription_id bigint,@patient_id bigint,@location_id bigint,@branch_id bigint,
            @prescription_item_id bigint,@medicine_id bigint,@batch_id bigint,@id bigint,@allergen nvarchar(200),
            @allergy_override_user_id bigint,@stored_allergy_override_reason nvarchar(500),
            @lock_result int,@lock_resource nvarchar(255);
    SELECT @dispensation_id=d.dispensation_id,@prescription_id=d.prescription_id,@patient_id=p.patient_id,
           @location_id=d.inventory_location_id,@branch_id=d.branch_id
    FROM dbo.dispensations d JOIN dbo.prescriptions p ON p.prescription_id=d.prescription_id
    WHERE d.public_id=@dispensation_public_id;
    SELECT @prescription_item_id=prescription_item_id,@medicine_id=medicine_id
    FROM dbo.prescription_items WHERE public_id=@prescription_item_public_id AND prescription_id=@prescription_id;
    SELECT @batch_id=medicine_batch_id FROM dbo.medicine_batches WHERE public_id=@batch_public_id;
    IF @dispensation_id IS NULL OR @prescription_item_id IS NULL OR @batch_id IS NULL
       THROW 53914,N'Phiên, dòng kê hoặc lô không tồn tại.',1;
    IF @idempotency_key IS NULL THROW 53921,N'Bắt buộc có Idempotency-Key.',1;
    EXEC dbo.sp_assert_permission @actor_user_id,'PHARMACY_DISPENSE',@branch_id;
    SET @lock_resource=CONCAT(N'pharmacy-stock:',@location_id,N':',@medicine_id);
    DECLARE @request_hash binary(32)=HASHBYTES('SHA2_256',CONCAT(@dispensation_public_id,N'|',
        @prescription_item_public_id,N'|',@batch_public_id,N'|',CONVERT(varchar(40),@quantity),N'|',
        COALESCE(TRIM(@allergy_override_reason),N''))),
        @old_hash binary(32),@old_status varchar(20),@old_resource bigint;
    -- Fast replay phải đứng trước safety recheck: một retry đã hoàn tất không được biến thành
    -- lỗi chỉ vì dị ứng mới được ghi nhận sau giao dịch gốc.
    SELECT @old_hash=request_hash,@old_status=status,@old_resource=resource_id
    FROM dbo.idempotency_requests
    WHERE actor_user_id=@actor_user_id AND operation_code='DISPENSE_ITEM' AND idempotency_key=@idempotency_key;
    IF @old_hash IS NOT NULL
    BEGIN
        IF @old_hash<>@request_hash THROW 53919,N'Idempotency key đã dùng với dữ liệu khác.',1;
        IF @old_status='COMPLETED'
        BEGIN
            SELECT @dispensation_item_public_id=public_id FROM dbo.dispensation_items
              WHERE dispensation_item_id=@old_resource;
            RETURN;
        END;
    END;
    SELECT TOP(1) @allergen=a.canonical_name
    FROM dbo.medicine_allergens ma
    JOIN dbo.allergens a ON a.allergen_id=ma.allergen_id AND a.is_active=1
    JOIN dbo.patient_allergies pa ON pa.patient_id IN
      (SELECT patient_id FROM dbo.v_patient_identity_members WHERE canonical_patient_id=
        (SELECT canonical_patient_id FROM dbo.v_patient_identity_members WHERE patient_id=@patient_id))
      AND pa.is_active=1
      AND pa.allergy_type='DRUG'
      AND (pa.allergen_id=a.allergen_id OR (pa.allergen_id IS NULL AND TRIM(pa.allergen_name)=a.canonical_name))
    WHERE ma.medicine_id=@medicine_id AND ma.is_active=1
    ORDER BY CASE pa.severity WHEN 'SEVERE' THEN 0 WHEN 'MODERATE' THEN 1 WHEN 'MILD' THEN 2 ELSE 3 END,
      a.canonical_name;
    IF @allergen IS NOT NULL AND LEN(TRIM(COALESCE(@allergy_override_reason,N'')))<10
       THROW 53923,N'Cấp phát trùng dị ứng hoạt chất; cần quyền override và lý do tối thiểu 10 ký tự.',1;
    IF @allergen IS NOT NULL
       EXEC dbo.sp_assert_permission @actor_user_id,'PHARMACY_ALLERGY_OVERRIDE',@branch_id;
    BEGIN TRY
        BEGIN TRANSACTION;
        SELECT @old_hash=request_hash,@old_status=status,@old_resource=resource_id
        FROM dbo.idempotency_requests WITH (UPDLOCK,HOLDLOCK)
        WHERE actor_user_id=@actor_user_id AND operation_code='DISPENSE_ITEM' AND idempotency_key=@idempotency_key;
        IF @old_hash IS NOT NULL
        BEGIN
            IF @old_hash<>@request_hash THROW 53919,N'Idempotency key đã dùng với dữ liệu khác.',1;
            IF @old_status<>'COMPLETED' THROW 53920,N'Yêu cầu cấp đang xử lý.',1;
            SELECT @dispensation_item_public_id=public_id FROM dbo.dispensation_items
              WHERE dispensation_item_id=@old_resource;
            COMMIT TRANSACTION; RETURN;
        END;
        INSERT dbo.idempotency_requests(actor_user_id,operation_code,idempotency_key,request_hash,status,expires_at_utc)
        VALUES(@actor_user_id,'DISPENSE_ITEM',@idempotency_key,@request_hash,'PROCESSING',DATEADD(DAY,30,SYSUTCDATETIME()));
        SET @allergen=NULL;
        SELECT TOP(1) @allergen=a.canonical_name
        FROM dbo.medicine_allergens ma
        JOIN dbo.allergens a ON a.allergen_id=ma.allergen_id AND a.is_active=1
        JOIN dbo.patient_allergies pa ON pa.patient_id IN
          (SELECT patient_id FROM dbo.v_patient_identity_members WHERE canonical_patient_id=
            (SELECT canonical_patient_id FROM dbo.v_patient_identity_members WHERE patient_id=@patient_id))
          AND pa.is_active=1
          AND pa.allergy_type='DRUG'
          AND (pa.allergen_id=a.allergen_id OR (pa.allergen_id IS NULL AND TRIM(pa.allergen_name)=a.canonical_name))
        WHERE ma.medicine_id=@medicine_id AND ma.is_active=1
        ORDER BY CASE pa.severity WHEN 'SEVERE' THEN 0 WHEN 'MODERATE' THEN 1 WHEN 'MILD' THEN 2 ELSE 3 END,
          a.canonical_name;
        IF @allergen IS NOT NULL AND LEN(TRIM(COALESCE(@allergy_override_reason,N'')))<10
           THROW 53923,N'Cấp phát trùng dị ứng hoạt chất; cần quyền override và lý do tối thiểu 10 ký tự.',1;
        IF @allergen IS NOT NULL
           EXEC dbo.sp_assert_permission @actor_user_id,'PHARMACY_ALLERGY_OVERRIDE',@branch_id;
        IF @allergen IS NOT NULL
        BEGIN
            SET @allergy_override_user_id=@actor_user_id;
            SET @stored_allergy_override_reason=TRIM(@allergy_override_reason);
        END;
        EXEC @lock_result=sys.sp_getapplock @Resource=@lock_resource,
            @LockMode='Exclusive',@LockOwner='Transaction',@LockTimeout=10000;
        IF @lock_result<0 THROW 53912,N'Không thể khóa tồn kho.',1;
        EXEC dbo.sp_dispense_prescription_item @actor_user_id,@dispensation_id,@prescription_item_id,
             @batch_id,@quantity,@id OUTPUT,@stored_allergy_override_reason,
             @allergy_override_by_user_id=@allergy_override_user_id;
        SELECT @dispensation_item_public_id=public_id FROM dbo.dispensation_items WHERE dispensation_item_id=@id;
        IF @allergen IS NOT NULL
        BEGIN
            DECLARE @audit_json nvarchar(max)=CONCAT(N'{"allergen":"',STRING_ESCAPE(@allergen,'json'),
                N'","reason":"',STRING_ESCAPE(@allergy_override_reason,'json'),N'"}');
            EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'DISPENSATION_ALLERGY_OVERRIDE',
                 'DISPENSATION_ITEM',@dispensation_item_public_id,NULL,@audit_json;
        END;
        UPDATE dbo.idempotency_requests SET status='COMPLETED',resource_type='DISPENSATION_ITEM',
            resource_id=@id,response_json=CONCAT(N'{"publicId":"',@dispensation_item_public_id,N'"}'),
            completed_at_utc=SYSUTCDATETIME()
        WHERE actor_user_id=@actor_user_id AND operation_code='DISPENSE_ITEM' AND idempotency_key=@idempotency_key;
        COMMIT TRANSACTION;
    END TRY BEGIN CATCH IF XACT_STATE()<>0 ROLLBACK TRANSACTION; THROW; END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_complete_dispensation
    @actor_user_id bigint,@dispensation_public_id uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @id bigint,@prescription_id bigint,@branch_id bigint,
            @is_expired bit=0,@transitioned bit=0;
    SELECT @id=dispensation_id,@prescription_id=prescription_id,@branch_id=branch_id
    FROM dbo.dispensations WHERE public_id=@dispensation_public_id;
    IF @id IS NULL THROW 53915,N'Phiên cấp phát không tồn tại.',1;
    EXEC dbo.sp_assert_permission @actor_user_id,'PHARMACY_DISPENSE',@branch_id;
    EXEC dbo.sp_expire_prescription_if_due @prescription_id=@prescription_id,
        @is_expired=@is_expired OUTPUT,@transitioned=@transitioned OUTPUT;
    IF @is_expired=1 THROW 53321,N'Đơn thuốc đã hết hạn.',1;
    EXEC dbo.sp_complete_dispensation @actor_user_id,@id;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_reverse_dispensation_item
    @actor_user_id bigint,@dispensation_item_public_id uniqueidentifier,
    @return_location_public_id uniqueidentifier,@disposition varchar(20),@reason nvarchar(500),
    @sellable_inspection_confirmed bit=0,
    @movement_public_id uniqueidentifier OUTPUT
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    DECLARE @item_id bigint,@location_id bigint,@batch_id bigint,@medicine_id bigint,@expiry date,
            @batch_status varchar(20),@branch_id bigint,@business_date date,@id bigint,@lock_result int,
            @lock_resource nvarchar(255);
    SELECT @item_id=di.dispensation_item_id,@batch_id=mb.medicine_batch_id,@medicine_id=mb.medicine_id,
           @expiry=mb.expiry_date,@batch_status=mb.status,@branch_id=d.branch_id
    FROM dbo.dispensation_items di JOIN dbo.medicine_batches mb ON mb.medicine_batch_id=di.medicine_batch_id
    JOIN dbo.dispensations d ON d.dispensation_id=di.dispensation_id
    WHERE di.public_id=@dispensation_item_public_id;
    SELECT @location_id=inventory_location_id FROM dbo.inventory_locations WHERE public_id=@return_location_public_id;
    IF @item_id IS NULL OR @location_id IS NULL THROW 53916,N'Dòng cấp hoặc kho trả không tồn tại.',1;
    EXEC dbo.sp_assert_permission @actor_user_id,'PHARMACY_DISPENSE',@branch_id;
    IF @disposition='SELLABLE' AND COALESCE(@sellable_inspection_confirmed,0)<>1
       THROW 53352,N'Hoàn về kho bán yêu cầu xác nhận kiểm tra chất lượng hàng trả.',1;
    IF @disposition<>'SELLABLE' AND COALESCE(@sellable_inspection_confirmed,0)<>0
       THROW 53352,N'Xác nhận kiểm tra kho bán chỉ hợp lệ với phân loại SELLABLE.',1;
    EXEC dbo.sp_get_branch_business_date @branch_id,NULL,@business_date OUTPUT;
    IF @disposition='SELLABLE' AND (@batch_status<>'AVAILABLE' OR @expiry<=@business_date)
       THROW 53353,N'Lô không còn đủ điều kiện bán; phải trả vào khu cách ly.',1;
    SET @lock_resource=CONCAT(N'pharmacy-stock:',@location_id,N':',@medicine_id);
    BEGIN TRY
        BEGIN TRANSACTION;
        EXEC @lock_result=sys.sp_getapplock @Resource=@lock_resource,
            @LockMode='Exclusive',@LockOwner='Transaction',@LockTimeout=10000;
        IF @lock_result<0 THROW 53912,N'Không thể khóa tồn kho.',1;
        EXEC dbo.sp_reverse_dispensation_item @actor_user_id=@actor_user_id,@dispensation_item_id=@item_id,
            @return_location_id=@location_id,@disposition=@disposition,@reason=@reason,
            @sellable_inspection_confirmed=@sellable_inspection_confirmed,@reversal_movement_id=@id OUTPUT;
        SELECT @movement_public_id=public_id FROM dbo.inventory_movements WHERE inventory_movement_id=@id;
        COMMIT TRANSACTION;
    END TRY BEGIN CATCH IF XACT_STATE()<>0 ROLLBACK TRANSACTION; THROW; END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_cancel_dispensation
    @actor_user_id bigint,@dispensation_public_id uniqueidentifier,@reason nvarchar(500)
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @id bigint=(SELECT dispensation_id FROM dbo.dispensations WHERE public_id=@dispensation_public_id);
    IF @id IS NULL THROW 53915,N'Phiên cấp phát không tồn tại.',1;
    EXEC dbo.sp_cancel_dispensation @actor_user_id,@id,@reason;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_reconcile_stock
    @actor_user_id bigint,@branch_public_id uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @branch_id bigint=(SELECT branch_id FROM dbo.branches WHERE public_id=@branch_public_id);
    IF @branch_id IS NULL THROW 53902,N'Chi nhánh không tồn tại.',1;
    EXEC dbo.sp_assert_permission @actor_user_id,'INVENTORY_MANAGE',@branch_id;
    SELECT CONVERT(varchar(36),l.public_id) AS locationPublicId,
           CONVERT(varchar(36),mb.public_id) AS batchPublicId,mb.batch_number AS batchNumber,
           CONVERT(varchar(30),ib.quantity_on_hand) AS balanceQuantity,
           CONVERT(varchar(30),COALESCE(SUM(im.quantity_delta),0)) AS ledgerQuantity
    FROM dbo.inventory_balances ib JOIN dbo.inventory_locations l ON l.inventory_location_id=ib.inventory_location_id
    JOIN dbo.medicine_batches mb ON mb.medicine_batch_id=ib.medicine_batch_id
    LEFT JOIN dbo.inventory_movements im ON im.inventory_location_id=ib.inventory_location_id
         AND im.medicine_batch_id=ib.medicine_batch_id
    WHERE l.branch_id=@branch_id
    GROUP BY l.public_id,mb.public_id,mb.batch_number,ib.quantity_on_hand
    HAVING ib.quantity_on_hand<>COALESCE(SUM(im.quantity_delta),0)
    ORDER BY l.public_id,mb.public_id;
END;
GO

/*=============================================================================
  18. COMMAND PROCEDURES - HÓA ĐƠN, THANH TOÁN VÀ HOÀN TIỀN
=============================================================================*/

CREATE OR ALTER PROCEDURE dbo.sp_create_invoice
    @actor_user_id bigint,
    @encounter_id bigint,
    @supersedes_invoice_id bigint = NULL,
    @invoice_id bigint OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @branch_id bigint,@patient_id bigint;
    SELECT @branch_id=branch_id,@patient_id=patient_id FROM dbo.encounters WHERE encounter_id=@encounter_id;
    EXEC dbo.sp_assert_permission @actor_user_id,'BILLING_MANAGE',@branch_id;

    BEGIN TRY
        BEGIN TRANSACTION;
        IF NOT EXISTS (SELECT 1 FROM dbo.encounters WITH (UPDLOCK,HOLDLOCK)
                       WHERE encounter_id=@encounter_id AND status IN ('IN_PROGRESS','COMPLETED','SIGNED'))
            THROW 53400,N'Lượt khám không ở trạng thái cho phép lập hóa đơn.',1;
        SELECT @invoice_id=invoice_id FROM dbo.invoices WITH (UPDLOCK,HOLDLOCK)
        WHERE encounter_id=@encounter_id AND is_active_invoice=1;
        IF @invoice_id IS NOT NULL BEGIN COMMIT TRANSACTION; RETURN; END;
        IF @supersedes_invoice_id IS NOT NULL AND NOT EXISTS
           (SELECT 1 FROM dbo.invoices WHERE invoice_id=@supersedes_invoice_id
            AND encounter_id=@encounter_id AND status='VOID')
            THROW 53401,N'Hóa đơn được thay thế không hợp lệ hoặc chưa VOID.',1;

        DECLARE @business_date date,@invoice_number varchar(40);
        EXEC dbo.sp_get_branch_business_date @branch_id,NULL,@business_date OUTPUT;
        EXEC dbo.sp_next_document_number @branch_id,'INVOICE',@business_date,'HD',@invoice_number OUTPUT;
        INSERT dbo.invoices
            (invoice_number,encounter_id,patient_id,branch_id,supersedes_invoice_id,status,
             subtotal_amount,discount_amount,tax_amount,insurance_amount,created_by_user_id,is_active_invoice)
        VALUES
            (@invoice_number,@encounter_id,@patient_id,@branch_id,@supersedes_invoice_id,'DRAFT',
             0,0,0,0,@actor_user_id,1);
        SET @invoice_id=SCOPE_IDENTITY();

        DECLARE @entity_id varchar(100)=(SELECT CONVERT(varchar(36),public_id) FROM dbo.invoices WHERE invoice_id=@invoice_id);
        EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'INVOICE_CREATED','INVOICE',@entity_id;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_sync_invoice_items
    @actor_user_id bigint,
    @invoice_id bigint
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @branch_id bigint;
    SELECT @branch_id=branch_id FROM dbo.invoices WHERE invoice_id=@invoice_id;
    EXEC dbo.sp_assert_permission @actor_user_id,'BILLING_MANAGE',@branch_id;

    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @encounter_id bigint,@status varchar(20);
        SELECT @encounter_id=encounter_id,@status=status
        FROM dbo.invoices WITH (UPDLOCK,HOLDLOCK) WHERE invoice_id=@invoice_id;
        IF @status<>'DRAFT' THROW 53402,N'Chỉ đồng bộ dòng cho hóa đơn DRAFT.',1;

        DELETE FROM dbo.invoice_items
        WHERE invoice_id=@invoice_id AND item_type IN ('SERVICE','MEDICINE');

        INSERT dbo.invoice_items
            (invoice_id,item_type,encounter_service_id,item_code_snapshot,item_name_snapshot,
             quantity,unit_price,discount_amount,tax_rate_percent)
        SELECT @invoice_id,'SERVICE',es.encounter_service_id,es.service_code_snapshot,
               es.service_name_snapshot,es.quantity,es.unit_price_snapshot,es.discount_amount,0
        FROM dbo.encounter_services es
        WHERE es.encounter_id=@encounter_id AND es.status='COMPLETED';

        INSERT dbo.invoice_items
            (invoice_id,item_type,dispensation_item_id,item_code_snapshot,item_name_snapshot,
             quantity,unit_price,discount_amount,tax_rate_percent)
        SELECT @invoice_id,'MEDICINE',di.dispensation_item_id,m.medicine_code,
               pi.medicine_name_snapshot,di.quantity,di.unit_price_snapshot,0,0
        FROM dbo.dispensation_items di
        JOIN dbo.prescription_items pi ON pi.prescription_item_id=di.prescription_item_id
        JOIN dbo.prescriptions p ON p.prescription_id=pi.prescription_id
        JOIN dbo.medicines m ON m.medicine_id=pi.medicine_id
        WHERE p.encounter_id=@encounter_id
          AND NOT EXISTS (SELECT 1 FROM dbo.dispensation_item_reversals r
                          WHERE r.dispensation_item_id=di.dispensation_item_id);

        DECLARE @entity_id varchar(100)=(SELECT CONVERT(varchar(36),public_id) FROM dbo.invoices WHERE invoice_id=@invoice_id);
        EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'INVOICE_ITEMS_SYNCHRONIZED',
             'INVOICE',@entity_id;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_add_manual_invoice_item
    @actor_user_id bigint,
    @invoice_id bigint,
    @item_code varchar(40)=NULL,
    @item_name nvarchar(300),
    @quantity decimal(18,3),
    @unit_price decimal(19,2),
    @discount_amount decimal(19,2)=0,
    @tax_rate_percent decimal(7,4)=0,
    @invoice_item_id bigint OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @branch_id bigint;
    SELECT @branch_id=branch_id FROM dbo.invoices WHERE invoice_id=@invoice_id;
    EXEC dbo.sp_assert_permission @actor_user_id,'BILLING_MANAGE',@branch_id;
    BEGIN TRY
        BEGIN TRANSACTION;
        IF NOT EXISTS (SELECT 1 FROM dbo.invoices WITH (UPDLOCK,HOLDLOCK)
                       WHERE invoice_id=@invoice_id AND status='DRAFT')
            THROW 53403,N'Hóa đơn không ở trạng thái DRAFT.',1;
        INSERT dbo.invoice_items
            (invoice_id,item_type,item_code_snapshot,item_name_snapshot,quantity,
             unit_price,discount_amount,tax_rate_percent)
        VALUES
            (@invoice_id,'OTHER',@item_code,@item_name,@quantity,@unit_price,@discount_amount,@tax_rate_percent);
        SET @invoice_item_id=SCOPE_IDENTITY();
        DECLARE @entity_id varchar(100)=(SELECT CONVERT(varchar(36),public_id) FROM dbo.invoice_items WHERE invoice_item_id=@invoice_item_id);
        EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'MANUAL_INVOICE_ITEM_ADDED',
             'INVOICE_ITEM',@entity_id;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_set_invoice_insurance_amount
    @actor_user_id bigint,
    @invoice_id bigint,
    @insurance_amount decimal(19,2)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @branch_id bigint;
    SELECT @branch_id=branch_id FROM dbo.invoices WHERE invoice_id=@invoice_id;
    EXEC dbo.sp_assert_permission @actor_user_id,'BILLING_MANAGE',@branch_id;
    BEGIN TRY
        BEGIN TRANSACTION;
        UPDATE dbo.invoices WITH (UPDLOCK,HOLDLOCK)
           SET insurance_amount=@insurance_amount,updated_at_utc=SYSUTCDATETIME()
         WHERE invoice_id=@invoice_id AND status='DRAFT'
           AND @insurance_amount BETWEEN 0 AND total_amount;
        IF @@ROWCOUNT=0 THROW 53404,N'Số tiền bảo hiểm không hợp lệ hoặc hóa đơn không còn DRAFT.',1;
        DECLARE @entity_id varchar(100)=(SELECT CONVERT(varchar(36),public_id) FROM dbo.invoices WHERE invoice_id=@invoice_id);
        EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'INVOICE_INSURANCE_UPDATED',
             'INVOICE',@entity_id;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_issue_invoice
    @actor_user_id bigint,
    @invoice_id bigint,
    @due_at_utc datetime2(3)=NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @branch_id bigint,@encounter_id bigint;
    SELECT @branch_id=branch_id,@encounter_id=encounter_id
    FROM dbo.invoices WHERE invoice_id=@invoice_id;
    EXEC dbo.sp_assert_permission @actor_user_id,'BILLING_MANAGE',@branch_id;
    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @billing_lock_result int,
                @billing_lock_resource nvarchar(255)=CONCAT(N'encounter-billing:',@encounter_id);
        EXEC @billing_lock_result=sys.sp_getapplock @Resource=@billing_lock_resource,
             @LockMode='Exclusive',@LockOwner='Transaction',@LockTimeout=10000;
        IF @billing_lock_result<0 THROW 53428,N'Không thể khóa nguồn tính tiền của lượt khám.',1;

        DECLARE @status varchar(20),@payable decimal(19,2),
                @encounter_status varchar(20),@invoice_public_id uniqueidentifier;
        SELECT @status=i.status,@payable=i.patient_payable_amount,@encounter_id=i.encounter_id,
               @encounter_status=e.status,@invoice_public_id=i.public_id
        FROM dbo.invoices i WITH (UPDLOCK,HOLDLOCK)
        JOIN dbo.encounters e WITH (UPDLOCK,HOLDLOCK) ON e.encounter_id=i.encounter_id
        WHERE i.invoice_id=@invoice_id;
        IF @status IN ('ISSUED','PARTIALLY_PAID','PAID') BEGIN COMMIT TRANSACTION; RETURN; END;
        IF @status<>'DRAFT' THROW 53405,N'Chỉ phát hành hóa đơn DRAFT.',1;
        IF @encounter_status NOT IN ('COMPLETED','SIGNED')
            THROW 53424,N'Chỉ phát hành khi lượt khám đã hoàn tất hoặc ký.',1;
        IF EXISTS (SELECT 1 FROM dbo.encounter_services WITH (UPDLOCK,HOLDLOCK)
                   WHERE encounter_id=@encounter_id AND status NOT IN ('COMPLETED','CANCELLED'))
            THROW 53425,N'Lượt khám còn dịch vụ chưa hoàn tất.',1;
        IF EXISTS (SELECT 1 FROM dbo.prescriptions WITH (UPDLOCK,HOLDLOCK)
                   WHERE encounter_id=@encounter_id AND status='DRAFT')
            THROW 53426,N'Lượt khám còn đơn thuốc nháp.',1;
        IF EXISTS (SELECT 1 FROM dbo.dispensations d WITH (UPDLOCK,HOLDLOCK)
                   JOIN dbo.prescriptions p ON p.prescription_id=d.prescription_id
                   WHERE p.encounter_id=@encounter_id AND d.status='DRAFT')
            THROW 53427,N'Lượt khám còn phiên cấp thuốc nháp.',1;

        /* Synchronize every billable source while the encounter and invoice are locked. */
        DELETE FROM dbo.invoice_items
        WHERE invoice_id=@invoice_id AND item_type IN ('SERVICE','MEDICINE');
        INSERT dbo.invoice_items
            (invoice_id,item_type,encounter_service_id,item_code_snapshot,item_name_snapshot,
             quantity,unit_price,discount_amount,tax_rate_percent)
        SELECT @invoice_id,'SERVICE',es.encounter_service_id,es.service_code_snapshot,
               es.service_name_snapshot,es.quantity,es.unit_price_snapshot,es.discount_amount,0
        FROM dbo.encounter_services es WITH (HOLDLOCK)
        WHERE es.encounter_id=@encounter_id AND es.status='COMPLETED';
        INSERT dbo.invoice_items
            (invoice_id,item_type,dispensation_item_id,item_code_snapshot,item_name_snapshot,
             quantity,unit_price,discount_amount,tax_rate_percent)
        SELECT @invoice_id,'MEDICINE',di.dispensation_item_id,m.medicine_code,
               pi.medicine_name_snapshot,di.quantity,di.unit_price_snapshot,0,0
        FROM dbo.dispensation_items di WITH (HOLDLOCK)
        JOIN dbo.prescription_items pi ON pi.prescription_item_id=di.prescription_item_id
        JOIN dbo.prescriptions p ON p.prescription_id=pi.prescription_id
        JOIN dbo.medicines m ON m.medicine_id=pi.medicine_id
        WHERE p.encounter_id=@encounter_id
          AND NOT EXISTS (SELECT 1 FROM dbo.dispensation_item_reversals r WITH (HOLDLOCK)
                          WHERE r.dispensation_item_id=di.dispensation_item_id);
        IF EXISTS
        (
            SELECT 1
            FROM dbo.encounter_services es WITH (UPDLOCK,HOLDLOCK)
            WHERE es.encounter_id=@encounter_id AND es.status='COMPLETED'
              AND NOT EXISTS
              (
                  SELECT 1 FROM dbo.invoice_items ii WITH (UPDLOCK,HOLDLOCK)
                  WHERE ii.invoice_id=@invoice_id
                    AND ii.encounter_service_id=es.encounter_service_id
              )
        ) OR EXISTS
        (
            SELECT 1
            FROM dbo.dispensation_items di WITH (UPDLOCK,HOLDLOCK)
            JOIN dbo.prescription_items pi ON pi.prescription_item_id=di.prescription_item_id
            JOIN dbo.prescriptions p ON p.prescription_id=pi.prescription_id
            WHERE p.encounter_id=@encounter_id
              AND NOT EXISTS
              (
                  SELECT 1 FROM dbo.dispensation_item_reversals r WITH (UPDLOCK,HOLDLOCK)
                  WHERE r.dispensation_item_id=di.dispensation_item_id
              )
              AND NOT EXISTS
              (
                  SELECT 1 FROM dbo.invoice_items ii WITH (UPDLOCK,HOLDLOCK)
                  WHERE ii.invoice_id=@invoice_id
                    AND ii.dispensation_item_id=di.dispensation_item_id
              )
        )
            THROW 53429,N'Nguồn tính tiền vừa thay đổi; chưa thể phát hành hóa đơn.',1;
        IF NOT EXISTS (SELECT 1 FROM dbo.invoice_items WITH (UPDLOCK,HOLDLOCK) WHERE invoice_id=@invoice_id)
            THROW 53406,N'Không thể phát hành hóa đơn rỗng.',1;
        SELECT @payable=patient_payable_amount FROM dbo.invoices WHERE invoice_id=@invoice_id;
        IF @payable<0 THROW 53407,N'Số bệnh nhân phải trả không hợp lệ.',1;
        DECLARE @prepaid decimal(19,2)=0;
        SELECT @prepaid=COALESCE(SUM(p.amount-COALESCE(refunds.refunded,0)),0)
        FROM dbo.registration_prepayments rp WITH (UPDLOCK,HOLDLOCK)
        JOIN dbo.payments p ON p.payment_id=rp.payment_id AND p.status='SUCCEEDED'
        OUTER APPLY (SELECT SUM(pr.amount) AS refunded
            FROM dbo.registration_refunds rr JOIN dbo.payment_refunds pr
                ON pr.payment_refund_id=rr.payment_refund_id AND pr.status='SUCCEEDED'
            WHERE rr.registration_prepayment_id=rp.registration_prepayment_id) refunds
        WHERE rp.encounter_id=@encounter_id AND rp.applied_invoice_id IS NULL;
        SELECT @prepaid=@prepaid+COALESCE(SUM(p.amount),0)
        FROM dbo.encounter_service_prepayments esp WITH (UPDLOCK,HOLDLOCK)
        JOIN dbo.encounter_services es ON es.encounter_service_id=esp.encounter_service_id
        JOIN dbo.payments p ON p.payment_id=esp.payment_id AND p.status='SUCCEEDED'
        WHERE es.encounter_id=@encounter_id AND esp.applied_invoice_id IS NULL;
        IF @prepaid>@payable THROW 53430,N'Tiền khám đã thu vượt tiền phải trả; cần hoàn phần dư trước khi phát hành.',1;
        INSERT dbo.payment_allocations(payment_id,invoice_id,allocated_amount)
        SELECT rp.payment_id,@invoice_id,p.amount-COALESCE(refunds.refunded,0)
        FROM dbo.registration_prepayments rp
        JOIN dbo.payments p ON p.payment_id=rp.payment_id AND p.status='SUCCEEDED'
        OUTER APPLY (SELECT SUM(pr.amount) AS refunded
            FROM dbo.registration_refunds rr JOIN dbo.payment_refunds pr
                ON pr.payment_refund_id=rr.payment_refund_id AND pr.status='SUCCEEDED'
            WHERE rr.registration_prepayment_id=rp.registration_prepayment_id) refunds
        WHERE rp.encounter_id=@encounter_id AND rp.applied_invoice_id IS NULL
          AND p.amount>COALESCE(refunds.refunded,0);
        INSERT dbo.payment_allocations(payment_id,invoice_id,allocated_amount)
        SELECT esp.payment_id,@invoice_id,p.amount
        FROM dbo.encounter_service_prepayments esp
        JOIN dbo.encounter_services es ON es.encounter_service_id=esp.encounter_service_id
        JOIN dbo.payments p ON p.payment_id=esp.payment_id AND p.status='SUCCEEDED'
        WHERE es.encounter_id=@encounter_id AND esp.applied_invoice_id IS NULL;
        UPDATE dbo.registration_prepayments SET applied_invoice_id=@invoice_id
        WHERE encounter_id=@encounter_id AND applied_invoice_id IS NULL;
        UPDATE esp SET applied_invoice_id=@invoice_id
        FROM dbo.encounter_service_prepayments esp
        JOIN dbo.encounter_services es ON es.encounter_service_id=esp.encounter_service_id
        WHERE es.encounter_id=@encounter_id AND esp.applied_invoice_id IS NULL;
        UPDATE dbo.invoices
           SET status=CASE WHEN @payable=@prepaid THEN 'PAID'
                           WHEN @prepaid>0 THEN 'PARTIALLY_PAID' ELSE 'ISSUED' END,
               issued_at_utc=SYSUTCDATETIME(),due_at_utc=COALESCE(@due_at_utc,SYSUTCDATETIME()),
               updated_at_utc=SYSUTCDATETIME()
         WHERE invoice_id=@invoice_id;
        INSERT dbo.outbox_events(aggregate_type,aggregate_id,event_type,payload_json)
        VALUES('INVOICE',CONVERT(varchar(36),@invoice_public_id),'INVOICE_ISSUED',
          CONCAT(N'{"invoicePublicId":"',CONVERT(varchar(36),@invoice_public_id),
            N'","encounterPublicId":"',(SELECT CONVERT(varchar(36),public_id) FROM dbo.encounters WHERE encounter_id=@encounter_id),N'"}'));
        DECLARE @entity_id varchar(100)=CONVERT(varchar(36),@invoice_public_id);
        EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'INVOICE_ISSUED','INVOICE',@entity_id;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_record_invoice_payment
    @actor_user_id bigint,
    @invoice_id bigint,
    @amount decimal(19,2),
    @payment_method varchar(20),
    @external_transaction_id nvarchar(150)=NULL,
    @idempotency_key uniqueidentifier,
    @notes nvarchar(500)=NULL,
    @payment_id bigint OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF @amount<=0 THROW 53408,N'Số tiền thanh toán phải lớn hơn 0.',1;
    DECLARE @branch_id bigint;
    SELECT @branch_id=branch_id FROM dbo.invoices WHERE invoice_id=@invoice_id;
    EXEC dbo.sp_assert_permission @actor_user_id,'PAYMENT_COLLECT',@branch_id;
    DECLARE @request_hash binary(32)=HASHBYTES('SHA2_256',CONCAT(
        @invoice_id,'|',@amount,'|',@payment_method,'|',COALESCE(@external_transaction_id,N'')));

    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @old_hash binary(32),@old_status varchar(20),@old_resource bigint;
        SELECT @old_hash=request_hash,@old_status=status,@old_resource=resource_id
        FROM dbo.idempotency_requests WITH (UPDLOCK,HOLDLOCK)
        WHERE actor_user_id=@actor_user_id AND operation_code='RECORD_PAYMENT'
          AND idempotency_key=@idempotency_key;
        IF @old_hash IS NOT NULL
        BEGIN
            IF @old_hash<>@request_hash THROW 53409,N'Idempotency key đã dùng với payload khác.',1;
            IF @old_status='COMPLETED' BEGIN SET @payment_id=@old_resource; COMMIT TRANSACTION; RETURN; END;
            THROW 53410,N'Yêu cầu thanh toán đang được xử lý.',1;
        END;
        INSERT dbo.idempotency_requests
            (actor_user_id,operation_code,idempotency_key,request_hash,status,expires_at_utc)
        VALUES (@actor_user_id,'RECORD_PAYMENT',@idempotency_key,@request_hash,'PROCESSING',DATEADD(DAY,30,SYSUTCDATETIME()));

        DECLARE @lock_result int,@resource nvarchar(255)=CONCAT(N'invoice-payment:',@invoice_id);
        EXEC @lock_result=sys.sp_getapplock @Resource=@resource,@LockMode='Exclusive',
             @LockOwner='Transaction',@LockTimeout=10000;
        IF @lock_result<0 THROW 53411,N'Không thể khóa thanh toán hóa đơn.',1;
        DECLARE @status varchar(20),@patient_id bigint,@payable decimal(19,2),
                @paid decimal(19,2),@refunded decimal(19,2),@due decimal(19,2);
        SELECT @status=status,@patient_id=patient_id,@payable=patient_payable_amount
        FROM dbo.invoices WITH (UPDLOCK,HOLDLOCK) WHERE invoice_id=@invoice_id;
        IF @status NOT IN ('ISSUED','PARTIALLY_PAID')
            THROW 53412,N'Hóa đơn không ở trạng thái cho phép thu tiền.',1;
        SELECT @paid=COALESCE(SUM(pa.allocated_amount),0)
        FROM dbo.payment_allocations pa JOIN dbo.payments p ON p.payment_id=pa.payment_id
        WHERE pa.invoice_id=@invoice_id AND p.status='SUCCEEDED';
        SELECT @refunded=COALESCE(SUM(ra.refunded_amount),0)
        FROM dbo.refund_allocations ra
        JOIN dbo.payment_refunds pr ON pr.payment_refund_id=ra.payment_refund_id AND pr.status='SUCCEEDED'
        JOIN dbo.payment_allocations pa ON pa.payment_allocation_id=ra.payment_allocation_id
        WHERE pa.invoice_id=@invoice_id;
        SET @due=@payable-COALESCE(@paid,0)+COALESCE(@refunded,0);
        IF @amount>@due THROW 53413,N'Số tiền thu vượt dư nợ hóa đơn.',1;

        DECLARE @business_date date,@payment_number varchar(40);
        EXEC dbo.sp_get_branch_business_date @branch_id,NULL,@business_date OUTPUT;
        EXEC dbo.sp_next_document_number @branch_id,'PAYMENT',@business_date,'TT',@payment_number OUTPUT;
        INSERT dbo.payments
            (payment_number,branch_id,patient_id,amount,payment_method,status,
             external_transaction_id,idempotency_key,received_by_user_id,notes)
        VALUES
            (@payment_number,@branch_id,@patient_id,@amount,@payment_method,'SUCCEEDED',
             @external_transaction_id,@idempotency_key,@actor_user_id,@notes);
        SET @payment_id=SCOPE_IDENTITY();
        INSERT dbo.payment_allocations(payment_id,invoice_id,allocated_amount)
        VALUES (@payment_id,@invoice_id,@amount);
        SET @due=@due-@amount;
        UPDATE dbo.invoices SET status=CASE WHEN @due=0 THEN 'PAID' ELSE 'PARTIALLY_PAID' END,
               updated_at_utc=SYSUTCDATETIME() WHERE invoice_id=@invoice_id;
        UPDATE dbo.idempotency_requests
           SET status='COMPLETED',resource_type='PAYMENT',resource_id=@payment_id,
               response_json=CONCAT(N'{"payment_id":',@payment_id,N'}'),completed_at_utc=SYSUTCDATETIME()
         WHERE actor_user_id=@actor_user_id AND operation_code='RECORD_PAYMENT'
           AND idempotency_key=@idempotency_key;

        DECLARE @payment_public_id uniqueidentifier=(SELECT public_id FROM dbo.payments WHERE payment_id=@payment_id),
                @invoice_public_id uniqueidentifier=(SELECT public_id FROM dbo.invoices WHERE invoice_id=@invoice_id);
        INSERT dbo.outbox_events(aggregate_type,aggregate_id,event_type,payload_json)
        VALUES('PAYMENT',CONVERT(varchar(36),@payment_public_id),'PAYMENT_RECORDED',
          CONCAT(N'{"paymentPublicId":"',CONVERT(varchar(36),@payment_public_id),
            N'","invoicePublicId":"',CONVERT(varchar(36),@invoice_public_id),
            N'","amount":"',CONVERT(varchar(30),@amount),N'"}'));
        DECLARE @entity_id varchar(100)=CONVERT(varchar(36),@payment_public_id);
        DECLARE @audit_json nvarchar(max)=CONCAT(N'{"invoicePublicId":"',CONVERT(varchar(36),@invoice_public_id),
          N'","amount":"',CONVERT(varchar(30),@amount),N'"}');
        EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'PAYMENT_RECORDED','PAYMENT',
             @entity_id,NULL,@audit_json;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_refund_payment_allocation
    @actor_user_id bigint,
    @payment_allocation_id bigint,
    @amount decimal(19,2),
    @refund_method varchar(20),
    @external_transaction_id nvarchar(150)=NULL,
    @idempotency_key uniqueidentifier,
    @reason nvarchar(500),
    @payment_refund_id bigint OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF @amount<=0 THROW 53414,N'Số tiền hoàn phải lớn hơn 0.',1;
    IF NULLIF(LTRIM(RTRIM(@reason)),N'') IS NULL THROW 53415,N'Bắt buộc nhập lý do hoàn tiền.',1;
    DECLARE @branch_id bigint;
    SELECT @branch_id=i.branch_id
    FROM dbo.payment_allocations pa JOIN dbo.invoices i ON i.invoice_id=pa.invoice_id
    WHERE pa.payment_allocation_id=@payment_allocation_id;
    EXEC dbo.sp_assert_permission @actor_user_id,'PAYMENT_REFUND',@branch_id;
    DECLARE @request_hash binary(32)=HASHBYTES('SHA2_256',CONCAT(
        @payment_allocation_id,'|',@amount,'|',@refund_method,'|',
        COALESCE(@external_transaction_id,N''),'|',@reason));

    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @old_hash binary(32),@old_status varchar(20),@old_resource bigint;
        SELECT @old_hash=request_hash,@old_status=status,@old_resource=resource_id
        FROM dbo.idempotency_requests WITH (UPDLOCK,HOLDLOCK)
        WHERE actor_user_id=@actor_user_id AND operation_code='REFUND_PAYMENT'
          AND idempotency_key=@idempotency_key;
        IF @old_hash IS NOT NULL
        BEGIN
            IF @old_hash<>@request_hash THROW 53416,N'Idempotency key đã dùng với payload khác.',1;
            IF @old_status='COMPLETED' BEGIN SET @payment_refund_id=@old_resource; COMMIT TRANSACTION; RETURN; END;
            THROW 53417,N'Yêu cầu hoàn tiền đang được xử lý.',1;
        END;
        INSERT dbo.idempotency_requests
            (actor_user_id,operation_code,idempotency_key,request_hash,status,expires_at_utc)
        VALUES (@actor_user_id,'REFUND_PAYMENT',@idempotency_key,@request_hash,'PROCESSING',DATEADD(DAY,30,SYSUTCDATETIME()));

        DECLARE @payment_id bigint,@invoice_id bigint,@allocated decimal(19,2),
                @patient_id bigint,@payment_status varchar(20),@refunded decimal(19,2);
        SELECT @payment_id=pa.payment_id,@invoice_id=pa.invoice_id,@allocated=pa.allocated_amount,
               @patient_id=p.patient_id,@payment_status=p.status
        FROM dbo.payment_allocations pa WITH (UPDLOCK,HOLDLOCK)
        JOIN dbo.payments p WITH (UPDLOCK,HOLDLOCK) ON p.payment_id=pa.payment_id
        WHERE pa.payment_allocation_id=@payment_allocation_id;
        IF @payment_status<>'SUCCEEDED' THROW 53418,N'Thanh toán gốc không thành công.',1;
        DECLARE @lock_result int,@resource nvarchar(255)=CONCAT(N'invoice-payment:',@invoice_id);
        EXEC @lock_result=sys.sp_getapplock @Resource=@resource,@LockMode='Exclusive',
             @LockOwner='Transaction',@LockTimeout=10000;
        IF @lock_result<0 THROW 53419,N'Không thể khóa hoàn tiền hóa đơn.',1;
        SELECT @refunded=COALESCE(SUM(ra.refunded_amount),0)
        FROM dbo.refund_allocations ra
        JOIN dbo.payment_refunds pr ON pr.payment_refund_id=ra.payment_refund_id AND pr.status='SUCCEEDED'
        WHERE ra.payment_allocation_id=@payment_allocation_id;
        IF @amount>@allocated-COALESCE(@refunded,0)
            THROW 53420,N'Số tiền hoàn vượt số còn có thể hoàn của phân bổ.',1;

        DECLARE @business_date date,@refund_number varchar(40);
        EXEC dbo.sp_get_branch_business_date @branch_id,NULL,@business_date OUTPUT;
        EXEC dbo.sp_next_document_number @branch_id,'REFUND',@business_date,'HT',@refund_number OUTPUT;
        INSERT dbo.payment_refunds
            (refund_number,payment_id,amount,refund_method,status,external_transaction_id,
             idempotency_key,reason,refunded_by_user_id)
        VALUES
            (@refund_number,@payment_id,@amount,@refund_method,'SUCCEEDED',@external_transaction_id,
             @idempotency_key,@reason,@actor_user_id);
        SET @payment_refund_id=SCOPE_IDENTITY();
        INSERT dbo.refund_allocations(payment_refund_id,payment_allocation_id,refunded_amount)
        VALUES (@payment_refund_id,@payment_allocation_id,@amount);

        DECLARE @balance_due decimal(19,2);
        SELECT @balance_due=balance_due FROM dbo.v_invoice_balances WHERE invoice_id=@invoice_id;
        UPDATE dbo.invoices
           SET status=CASE WHEN @balance_due=patient_payable_amount THEN 'ISSUED'
                           WHEN @balance_due>0 THEN 'PARTIALLY_PAID' ELSE 'PAID' END,
               updated_at_utc=SYSUTCDATETIME()
         WHERE invoice_id=@invoice_id;
        UPDATE dbo.idempotency_requests
           SET status='COMPLETED',resource_type='PAYMENT_REFUND',resource_id=@payment_refund_id,
               response_json=CONCAT(N'{"payment_refund_id":',@payment_refund_id,N'}'),
               completed_at_utc=SYSUTCDATETIME()
         WHERE actor_user_id=@actor_user_id AND operation_code='REFUND_PAYMENT'
           AND idempotency_key=@idempotency_key;

        DECLARE @refund_public_id uniqueidentifier=(SELECT public_id FROM dbo.payment_refunds WHERE payment_refund_id=@payment_refund_id),
                @invoice_public_id uniqueidentifier=(SELECT public_id FROM dbo.invoices WHERE invoice_id=@invoice_id);
        INSERT dbo.outbox_events(aggregate_type,aggregate_id,event_type,payload_json)
        VALUES('PAYMENT_REFUND',CONVERT(varchar(36),@refund_public_id),'PAYMENT_REFUNDED',
          CONCAT(N'{"refundPublicId":"',CONVERT(varchar(36),@refund_public_id),
            N'","invoicePublicId":"',CONVERT(varchar(36),@invoice_public_id),
            N'","amount":"',CONVERT(varchar(30),@amount),N'"}'));
        DECLARE @entity_id varchar(100)=CONVERT(varchar(36),@refund_public_id);
        DECLARE @audit_json nvarchar(max)=CONCAT(N'{"invoicePublicId":"',CONVERT(varchar(36),@invoice_public_id),
          N'","amount":"',CONVERT(varchar(30),@amount),N'"}');
        EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'PAYMENT_REFUNDED','PAYMENT_REFUND',
             @entity_id,NULL,@audit_json;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_void_invoice
    @actor_user_id bigint,
    @invoice_id bigint,
    @reason nvarchar(500)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF NULLIF(LTRIM(RTRIM(@reason)),N'') IS NULL THROW 53421,N'Bắt buộc nhập lý do VOID.',1;
    DECLARE @branch_id bigint;
    SELECT @branch_id=branch_id FROM dbo.invoices WHERE invoice_id=@invoice_id;
    EXEC dbo.sp_assert_permission @actor_user_id,'BILLING_MANAGE',@branch_id;

    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @status varchar(20),@net_paid decimal(19,2);
        SELECT @status=status FROM dbo.invoices WITH (UPDLOCK,HOLDLOCK) WHERE invoice_id=@invoice_id;
        IF @status='VOID' BEGIN COMMIT TRANSACTION; RETURN; END;
        IF @status NOT IN ('DRAFT','ISSUED') THROW 53422,N'Hóa đơn đang có thanh toán hoặc trạng thái không cho phép VOID.',1;
        SELECT @net_paid=paid_amount-refunded_amount FROM dbo.v_invoice_balances WHERE invoice_id=@invoice_id;
        IF COALESCE(@net_paid,0)<>0 THROW 53423,N'Phải hoàn hết tiền trước khi VOID hóa đơn.',1;
        UPDATE dbo.invoices SET status='VOID',is_active_invoice=0,voided_at_utc=SYSUTCDATETIME(),
               voided_by_user_id=@actor_user_id,void_reason=@reason,updated_at_utc=SYSUTCDATETIME()
        WHERE invoice_id=@invoice_id;
        DECLARE @invoice_public_id uniqueidentifier=(SELECT public_id FROM dbo.invoices WHERE invoice_id=@invoice_id);
        INSERT dbo.outbox_events(aggregate_type,aggregate_id,event_type,payload_json)
        VALUES('INVOICE',CONVERT(varchar(36),@invoice_public_id),'INVOICE_VOIDED',
          CONCAT(N'{"invoicePublicId":"',CONVERT(varchar(36),@invoice_public_id),N'"}'));
        DECLARE @entity_id varchar(100)=CONVERT(varchar(36),@invoice_public_id);
        DECLARE @audit_json nvarchar(max)=CONCAT(N'{"reason":"',STRING_ESCAPE(@reason,'json'),N'"}');
        EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'INVOICE_VOIDED','INVOICE',
             @entity_id,NULL,@audit_json;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

/* Slice 13: public billing boundary. Bigint commands above are internal only. */
CREATE OR ALTER PROCEDURE dbo.sp_clinic_billing_branches @actor_user_id bigint
AS
BEGIN
    SET NOCOUNT ON;
    EXEC dbo.sp_assert_actor @actor_user_id;
    SELECT DISTINCT CONVERT(varchar(36),b.public_id) AS publicId,b.branch_code AS code,
           b.branch_name AS name,b.timezone_name AS timezoneName,
           b.medical_license_no AS medicalLicenseNo,b.phone,b.email,b.address_line AS addressLine,
           b.ward,b.district,b.province
    FROM dbo.branches b JOIN dbo.v_clinic_principal_v1 p ON p.user_id=@actor_user_id
    WHERE b.is_active=1 AND p.permission_code IN ('BILLING_MANAGE','PAYMENT_COLLECT','PAYMENT_REFUND')
      AND (p.role_branch_id IS NULL OR p.role_branch_id=b.branch_id)
    ORDER BY name;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_billing_workspace
    @actor_user_id bigint,@branch_public_id uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @branch_id bigint=(SELECT branch_id FROM dbo.branches WHERE public_id=@branch_public_id AND is_active=1);
    IF @branch_id IS NULL THROW 54001,N'Chi nhánh không tồn tại.',1;
    EXEC dbo.sp_assert_actor @actor_user_id;
    IF NOT EXISTS (SELECT 1 FROM dbo.v_clinic_principal_v1 p WHERE p.user_id=@actor_user_id
       AND p.permission_code IN ('BILLING_MANAGE','PAYMENT_COLLECT','PAYMENT_REFUND')
       AND (p.role_branch_id IS NULL OR p.role_branch_id=@branch_id))
        THROW 51002,N'Không có quyền thu ngân tại chi nhánh.',1;

    SELECT TOP(300) CONVERT(varchar(36),e.public_id) AS publicId,e.encounter_code AS code,e.status,
           e.completed_at_utc AS completedAtUtc,CONVERT(varchar(36),pat.public_id) AS patientPublicId,
           pat.patient_code AS patientCode,pat.full_name AS patientName,
           CONVERT(varchar(36),i.public_id) AS activeInvoicePublicId,i.status AS activeInvoiceStatus
    FROM dbo.encounters e JOIN dbo.patients pat ON pat.patient_id=e.patient_id
    LEFT JOIN dbo.invoices i ON i.encounter_id=e.encounter_id AND i.is_active_invoice=1
    WHERE e.branch_id=@branch_id AND e.status IN ('IN_PROGRESS','COMPLETED','SIGNED')
    ORDER BY COALESCE(e.completed_at_utc,e.started_at_utc,e.arrived_at_utc) DESC,e.encounter_id DESC;

    SELECT TOP(300) CONVERT(varchar(36),i.public_id) AS publicId,i.invoice_number AS number,i.status,
           CONVERT(varchar(36),e.public_id) AS encounterPublicId,e.encounter_code AS encounterCode,
           CONVERT(varchar(36),pat.public_id) AS patientPublicId,pat.patient_code AS patientCode,
           pat.full_name AS patientName,'VND' AS currency,CONVERT(varchar(30),i.patient_payable_amount) AS patientPayableAmount,
           CONVERT(varchar(30),bal.paid_amount) AS paidAmount,
           CONVERT(varchar(30),bal.refunded_amount) AS refundedAmount,
           CONVERT(varchar(30),bal.balance_due) AS balanceDue,i.issued_at_utc AS issuedAtUtc,
           i.created_at_utc AS createdAtUtc
    FROM dbo.invoices i JOIN dbo.encounters e ON e.encounter_id=i.encounter_id
    JOIN dbo.patients pat ON pat.patient_id=i.patient_id
    JOIN dbo.v_invoice_balances bal ON bal.invoice_id=i.invoice_id
    WHERE i.branch_id=@branch_id
    ORDER BY i.created_at_utc DESC,i.invoice_id DESC;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_get_invoice
    @actor_user_id bigint,@invoice_public_id uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @invoice_id bigint,@branch_id bigint;
    SELECT @invoice_id=invoice_id,@branch_id=branch_id FROM dbo.invoices WHERE public_id=@invoice_public_id;
    IF @invoice_id IS NULL THROW 54002,N'Hóa đơn không tồn tại.',1;
    EXEC dbo.sp_assert_actor @actor_user_id;
    IF NOT EXISTS (SELECT 1 FROM dbo.v_clinic_principal_v1 p WHERE p.user_id=@actor_user_id
       AND p.permission_code IN ('BILLING_MANAGE','PAYMENT_COLLECT','PAYMENT_REFUND')
       AND (p.role_branch_id IS NULL OR p.role_branch_id=@branch_id))
        THROW 51002,N'Không có quyền đọc hóa đơn tại chi nhánh.',1;

    SELECT CONVERT(varchar(36),i.public_id) AS publicId,i.invoice_number AS number,i.status,
           CONVERT(varchar(36),e.public_id) AS encounterPublicId,e.encounter_code AS encounterCode,
           CONVERT(varchar(36),pat.public_id) AS patientPublicId,pat.patient_code AS patientCode,
           pat.full_name AS patientName,CONVERT(varchar(36),old.public_id) AS supersedesInvoicePublicId,
           'VND' AS currency,CONVERT(varchar(30),i.subtotal_amount) AS subtotalAmount,
           CONVERT(varchar(30),i.discount_amount) AS discountAmount,
           CONVERT(varchar(30),i.tax_amount) AS taxAmount,
           CONVERT(varchar(30),i.total_amount) AS totalAmount,
           CONVERT(varchar(30),i.insurance_amount) AS insuranceAmount,
           CONVERT(varchar(30),i.patient_payable_amount) AS patientPayableAmount,
           CONVERT(varchar(30),bal.paid_amount) AS paidAmount,
           CONVERT(varchar(30),bal.refunded_amount) AS refundedAmount,
           CONVERT(varchar(30),bal.balance_due) AS balanceDue,
           i.issued_at_utc AS issuedAtUtc,i.due_at_utc AS dueAtUtc,i.voided_at_utc AS voidedAtUtc,
           i.void_reason AS voidReason,i.created_at_utc AS createdAtUtc
    FROM dbo.invoices i JOIN dbo.encounters e ON e.encounter_id=i.encounter_id
    JOIN dbo.patients pat ON pat.patient_id=i.patient_id
    JOIN dbo.v_invoice_balances bal ON bal.invoice_id=i.invoice_id
    LEFT JOIN dbo.invoices old ON old.invoice_id=i.supersedes_invoice_id
    WHERE i.invoice_id=@invoice_id;

    SELECT CONVERT(varchar(36),ii.public_id) AS publicId,ii.item_type AS type,
           ii.item_code_snapshot AS code,ii.item_name_snapshot AS name,
           CONVERT(varchar(30),ii.quantity) AS quantity,CONVERT(varchar(30),ii.unit_price) AS unitPrice,
           CONVERT(varchar(30),ii.discount_amount) AS discountAmount,
           CONVERT(varchar(30),ii.tax_rate_percent) AS taxRatePercent,
           CONVERT(varchar(30),ii.line_total) AS lineTotal
    FROM dbo.invoice_items ii WHERE ii.invoice_id=@invoice_id ORDER BY ii.invoice_item_id;

    SELECT CONVERT(varchar(36),pa.public_id) AS publicId,
           CONVERT(varchar(36),p.public_id) AS paymentPublicId,p.payment_number AS number,
           CONVERT(varchar(30),pa.allocated_amount) AS amount,p.payment_method AS method,p.status,
           p.external_transaction_id AS externalTransactionId,p.paid_at_utc AS paidAtUtc,
           CONVERT(varchar(30),pa.allocated_amount-COALESCE(r.refunded,0)) AS refundableAmount
    FROM dbo.payment_allocations pa JOIN dbo.payments p ON p.payment_id=pa.payment_id
    OUTER APPLY (SELECT SUM(ra.refunded_amount) AS refunded
      FROM dbo.refund_allocations ra JOIN dbo.payment_refunds pr ON pr.payment_refund_id=ra.payment_refund_id
       AND pr.status='SUCCEEDED' WHERE ra.payment_allocation_id=pa.payment_allocation_id) r
    WHERE pa.invoice_id=@invoice_id ORDER BY pa.payment_allocation_id;

    SELECT CONVERT(varchar(36),pr.public_id) AS publicId,
           CONVERT(varchar(36),ra.public_id) AS allocationPublicId,
           CONVERT(varchar(36),pa.public_id) AS paymentAllocationPublicId,
           pr.refund_number AS number,CONVERT(varchar(30),ra.refunded_amount) AS amount,
           pr.refund_method AS method,pr.status,pr.reason,pr.refunded_at_utc AS refundedAtUtc
    FROM dbo.refund_allocations ra JOIN dbo.payment_refunds pr ON pr.payment_refund_id=ra.payment_refund_id
    JOIN dbo.payment_allocations pa ON pa.payment_allocation_id=ra.payment_allocation_id
    WHERE pa.invoice_id=@invoice_id ORDER BY pr.refunded_at_utc,pr.payment_refund_id;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_create_invoice
    @actor_user_id bigint,@encounter_public_id uniqueidentifier,
    @supersedes_invoice_public_id uniqueidentifier=NULL,@invoice_public_id uniqueidentifier OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @encounter_id bigint=(SELECT encounter_id FROM dbo.encounters WHERE public_id=@encounter_public_id),
            @supersedes_id bigint=(SELECT invoice_id FROM dbo.invoices WHERE public_id=@supersedes_invoice_public_id),
            @invoice_id bigint;
    IF @encounter_id IS NULL THROW 54003,N'Lượt khám không tồn tại.',1;
    IF @supersedes_invoice_public_id IS NOT NULL AND @supersedes_id IS NULL
        THROW 54002,N'Hóa đơn thay thế không tồn tại.',1;
    EXEC dbo.sp_create_invoice @actor_user_id,@encounter_id,@supersedes_id,@invoice_id OUTPUT;
    SELECT @invoice_public_id=public_id FROM dbo.invoices WHERE invoice_id=@invoice_id;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_sync_invoice
    @actor_user_id bigint,@invoice_public_id uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @invoice_id bigint=(SELECT invoice_id FROM dbo.invoices WHERE public_id=@invoice_public_id);
    IF @invoice_id IS NULL THROW 54002,N'Hóa đơn không tồn tại.',1;
    EXEC dbo.sp_sync_invoice_items @actor_user_id,@invoice_id;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_add_manual_invoice_item
    @actor_user_id bigint,@invoice_public_id uniqueidentifier,@item_code varchar(40)=NULL,
    @item_name nvarchar(300),@quantity decimal(18,3),@unit_price decimal(19,2),
    @discount_amount decimal(19,2)=0,@tax_rate_percent decimal(7,4)=0,
    @invoice_item_public_id uniqueidentifier OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @invoice_id bigint=(SELECT invoice_id FROM dbo.invoices WHERE public_id=@invoice_public_id),@item_id bigint;
    IF @invoice_id IS NULL THROW 54002,N'Hóa đơn không tồn tại.',1;
    EXEC dbo.sp_add_manual_invoice_item @actor_user_id,@invoice_id,@item_code,@item_name,@quantity,
      @unit_price,@discount_amount,@tax_rate_percent,@item_id OUTPUT;
    SELECT @invoice_item_public_id=public_id FROM dbo.invoice_items WHERE invoice_item_id=@item_id;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_set_invoice_insurance
    @actor_user_id bigint,@invoice_public_id uniqueidentifier,@insurance_amount decimal(19,2)
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @invoice_id bigint=(SELECT invoice_id FROM dbo.invoices WHERE public_id=@invoice_public_id);
    IF @invoice_id IS NULL THROW 54002,N'Hóa đơn không tồn tại.',1;
    EXEC dbo.sp_set_invoice_insurance_amount @actor_user_id,@invoice_id,@insurance_amount;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_issue_invoice
    @actor_user_id bigint,@invoice_public_id uniqueidentifier,@due_at_utc datetime2(3)=NULL,
    @idempotency_key uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF @idempotency_key IS NULL THROW 54004,N'Bắt buộc có Idempotency-Key.',1;
    DECLARE @invoice_id bigint=(SELECT invoice_id FROM dbo.invoices WHERE public_id=@invoice_public_id),
            @request_hash binary(32)=HASHBYTES('SHA2_256',CONCAT(@invoice_public_id,N'|',COALESCE(CONVERT(varchar(33),@due_at_utc,126),N'')));
    IF @invoice_id IS NULL THROW 54002,N'Hóa đơn không tồn tại.',1;
    BEGIN TRY
      BEGIN TRANSACTION;
      DECLARE @old_hash binary(32),@old_status varchar(20);
      SELECT @old_hash=request_hash,@old_status=status FROM dbo.idempotency_requests WITH (UPDLOCK,HOLDLOCK)
      WHERE actor_user_id=@actor_user_id AND operation_code='ISSUE_INVOICE' AND idempotency_key=@idempotency_key;
      IF @old_hash IS NOT NULL
      BEGIN
        IF @old_hash<>@request_hash THROW 54005,N'Idempotency key đã dùng với nội dung khác.',1;
        IF @old_status='COMPLETED' BEGIN COMMIT TRANSACTION; RETURN; END;
        THROW 54006,N'Yêu cầu phát hành đang được xử lý.',1;
      END;
      INSERT dbo.idempotency_requests(actor_user_id,operation_code,idempotency_key,request_hash,status,expires_at_utc)
      VALUES(@actor_user_id,'ISSUE_INVOICE',@idempotency_key,@request_hash,'PROCESSING',DATEADD(DAY,30,SYSUTCDATETIME()));
      EXEC dbo.sp_issue_invoice @actor_user_id,@invoice_id,@due_at_utc;
      UPDATE dbo.idempotency_requests SET status='COMPLETED',resource_type='INVOICE',resource_id=@invoice_id,
        response_json=CONCAT(N'{"publicId":"',CONVERT(varchar(36),@invoice_public_id),N'"}'),completed_at_utc=SYSUTCDATETIME()
      WHERE actor_user_id=@actor_user_id AND operation_code='ISSUE_INVOICE' AND idempotency_key=@idempotency_key;
      COMMIT TRANSACTION;
    END TRY BEGIN CATCH IF XACT_STATE()<>0 ROLLBACK TRANSACTION; THROW; END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_record_invoice_payment
    @actor_user_id bigint,@invoice_public_id uniqueidentifier,@amount decimal(19,2),
    @payment_method varchar(20),@external_transaction_id nvarchar(150)=NULL,
    @idempotency_key uniqueidentifier,@notes nvarchar(500)=NULL,
    @payment_public_id uniqueidentifier OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @invoice_id bigint=(SELECT invoice_id FROM dbo.invoices WHERE public_id=@invoice_public_id),@payment_id bigint;
    IF @invoice_id IS NULL THROW 54002,N'Hóa đơn không tồn tại.',1;
    EXEC dbo.sp_record_invoice_payment @actor_user_id,@invoice_id,@amount,@payment_method,
      @external_transaction_id,@idempotency_key,@notes,@payment_id OUTPUT;
    SELECT @payment_public_id=public_id FROM dbo.payments WHERE payment_id=@payment_id;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_refund_payment
    @actor_user_id bigint,@payment_allocation_public_id uniqueidentifier,@amount decimal(19,2),
    @refund_method varchar(20),@external_transaction_id nvarchar(150)=NULL,
    @idempotency_key uniqueidentifier,@reason nvarchar(500),
    @refund_public_id uniqueidentifier OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @allocation_id bigint=(SELECT payment_allocation_id FROM dbo.payment_allocations
      WHERE public_id=@payment_allocation_public_id),@refund_id bigint;
    IF @allocation_id IS NULL THROW 54007,N'Phân bổ thanh toán không tồn tại.',1;
    EXEC dbo.sp_refund_payment_allocation @actor_user_id,@allocation_id,@amount,@refund_method,
      @external_transaction_id,@idempotency_key,@reason,@refund_id OUTPUT;
    SELECT @refund_public_id=public_id FROM dbo.payment_refunds WHERE payment_refund_id=@refund_id;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_void_invoice
    @actor_user_id bigint,@invoice_public_id uniqueidentifier,@reason nvarchar(500)
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @invoice_id bigint=(SELECT invoice_id FROM dbo.invoices WHERE public_id=@invoice_public_id);
    IF @invoice_id IS NULL THROW 54002,N'Hóa đơn không tồn tại.',1;
    EXEC dbo.sp_void_invoice @actor_user_id,@invoice_id,@reason;
END;
GO

/*=============================================================================
  SLICE 14: BÁO CÁO VẬN HÀNH, DOANH THU VÀ SỬ DỤNG/TỒN KHO
=============================================================================*/

CREATE OR ALTER PROCEDURE dbo.sp_clinic_report_branches
    @actor_user_id bigint
AS
BEGIN
    SET NOCOUNT ON;
    EXEC dbo.sp_assert_actor @actor_user_id=@actor_user_id;

    SELECT b.public_id AS publicId,b.branch_code AS code,b.branch_name AS name,
           b.timezone_name AS timezoneName,
           CONVERT(bit,CASE WHEN EXISTS(
             SELECT 1 FROM dbo.user_roles ur
             JOIN dbo.roles r ON r.role_id=ur.role_id AND r.is_active=1
             LEFT JOIN dbo.role_permissions rp ON rp.role_id=r.role_id
             LEFT JOIN dbo.permissions p ON p.permission_id=rp.permission_id
             WHERE ur.user_id=@actor_user_id AND ur.is_active=1
               AND ur.valid_from_utc<=SYSUTCDATETIME()
               AND (ur.valid_to_utc IS NULL OR ur.valid_to_utc>SYSUTCDATETIME())
               AND (ur.branch_id IS NULL OR ur.branch_id=b.branch_id)
               AND (r.role_code IN ('ADMIN','MANAGER') OR p.permission_code IN ('APPOINTMENTS_MANAGE','QUEUE_MANAGE'))
           ) THEN 1 ELSE 0 END) AS canViewOperations,
           CONVERT(bit,CASE WHEN EXISTS(
             SELECT 1 FROM dbo.user_roles ur
             JOIN dbo.roles r ON r.role_id=ur.role_id AND r.is_active=1
             LEFT JOIN dbo.role_permissions rp ON rp.role_id=r.role_id
             LEFT JOIN dbo.permissions p ON p.permission_id=rp.permission_id
             WHERE ur.user_id=@actor_user_id AND ur.is_active=1
               AND ur.valid_from_utc<=SYSUTCDATETIME()
               AND (ur.valid_to_utc IS NULL OR ur.valid_to_utc>SYSUTCDATETIME())
               AND (ur.branch_id IS NULL OR ur.branch_id=b.branch_id)
               AND (r.role_code IN ('ADMIN','MANAGER') OR p.permission_code='BILLING_MANAGE')
           ) THEN 1 ELSE 0 END) AS canViewRevenue,
           CONVERT(bit,CASE WHEN EXISTS(
             SELECT 1 FROM dbo.user_roles ur
             JOIN dbo.roles r ON r.role_id=ur.role_id AND r.is_active=1
             LEFT JOIN dbo.role_permissions rp ON rp.role_id=r.role_id
             LEFT JOIN dbo.permissions p ON p.permission_id=rp.permission_id
             WHERE ur.user_id=@actor_user_id AND ur.is_active=1
               AND ur.valid_from_utc<=SYSUTCDATETIME()
               AND (ur.valid_to_utc IS NULL OR ur.valid_to_utc>SYSUTCDATETIME())
               AND (ur.branch_id IS NULL OR ur.branch_id=b.branch_id)
               AND (r.role_code IN ('ADMIN','MANAGER') OR p.permission_code='INVENTORY_MANAGE')
           ) THEN 1 ELSE 0 END) AS canViewInventory
    FROM dbo.branches b
    WHERE b.is_active=1 AND EXISTS(
      SELECT 1 FROM dbo.user_roles ur
      JOIN dbo.roles r ON r.role_id=ur.role_id AND r.is_active=1
      LEFT JOIN dbo.role_permissions rp ON rp.role_id=r.role_id
      LEFT JOIN dbo.permissions p ON p.permission_id=rp.permission_id
      WHERE ur.user_id=@actor_user_id AND ur.is_active=1
        AND ur.valid_from_utc<=SYSUTCDATETIME()
        AND (ur.valid_to_utc IS NULL OR ur.valid_to_utc>SYSUTCDATETIME())
        AND (ur.branch_id IS NULL OR ur.branch_id=b.branch_id)
        AND (r.role_code='ADMIN' OR p.permission_code='REPORTS_VIEW')
    )
    ORDER BY b.branch_name;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_operations_report
    @actor_user_id bigint,
    @branch_public_id uniqueidentifier,
    @from_date date,
    @to_date date
AS
BEGIN
    SET NOCOUNT ON;
    IF @from_date IS NULL OR @to_date IS NULL OR @to_date<@from_date OR DATEDIFF(DAY,@from_date,@to_date)>366
        THROW 54100,N'Khoảng báo cáo không hợp lệ hoặc vượt quá 366 ngày.',1;
    DECLARE @branch_id bigint,@timezone sysname,@from_utc datetime2(3),@to_utc datetime2(3);
    SELECT @branch_id=branch_id,@timezone=timezone_name FROM dbo.branches WHERE public_id=@branch_public_id AND is_active=1;
    IF @branch_id IS NULL THROW 54101,N'Không tìm thấy chi nhánh báo cáo.',1;
    EXEC dbo.sp_assert_permission @actor_user_id=@actor_user_id,@permission_code='REPORTS_VIEW',@branch_id=@branch_id;
    IF NOT EXISTS(
      SELECT 1 FROM dbo.user_roles ur JOIN dbo.roles r ON r.role_id=ur.role_id AND r.is_active=1
      LEFT JOIN dbo.role_permissions rp ON rp.role_id=r.role_id LEFT JOIN dbo.permissions p ON p.permission_id=rp.permission_id
      WHERE ur.user_id=@actor_user_id AND ur.is_active=1 AND ur.valid_from_utc<=SYSUTCDATETIME()
        AND (ur.valid_to_utc IS NULL OR ur.valid_to_utc>SYSUTCDATETIME()) AND (ur.branch_id IS NULL OR ur.branch_id=@branch_id)
        AND (r.role_code IN ('ADMIN','MANAGER') OR p.permission_code IN ('APPOINTMENTS_MANAGE','QUEUE_MANAGE')))
      THROW 54102,N'Không có quyền xem báo cáo vận hành.',1;
    SET @from_utc=CONVERT(datetime2(3),(CONVERT(datetime2(0),@from_date) AT TIME ZONE @timezone) AT TIME ZONE 'UTC');
    SET @to_utc=CONVERT(datetime2(3),(CONVERT(datetime2(0),DATEADD(DAY,1,@to_date)) AT TIME ZONE @timezone) AT TIME ZONE 'UTC');

    SELECT
      (SELECT COUNT_BIG(*) FROM dbo.appointments a WHERE a.branch_id=@branch_id AND a.scheduled_start_utc>=@from_utc AND a.scheduled_start_utc<@to_utc) AS appointmentCount,
      (SELECT COUNT_BIG(*) FROM dbo.appointments a WHERE a.branch_id=@branch_id AND a.scheduled_start_utc>=@from_utc AND a.scheduled_start_utc<@to_utc AND a.status IN ('CONFIRMED','CHECKED_IN','IN_PROGRESS','COMPLETED')) AS confirmedCount,
      (SELECT COUNT_BIG(*) FROM dbo.appointments a WHERE a.branch_id=@branch_id AND a.scheduled_start_utc>=@from_utc AND a.scheduled_start_utc<@to_utc AND a.status='CANCELLED') AS cancelledCount,
      (SELECT COUNT_BIG(*) FROM dbo.appointments a WHERE a.branch_id=@branch_id AND a.scheduled_start_utc>=@from_utc AND a.scheduled_start_utc<@to_utc AND a.status='NO_SHOW') AS noShowCount,
      (SELECT COUNT_BIG(*) FROM dbo.encounters e WHERE e.branch_id=@branch_id AND e.arrived_at_utc>=@from_utc AND e.arrived_at_utc<@to_utc) AS encounterCount,
      (SELECT COUNT_BIG(*) FROM dbo.encounters e WHERE e.branch_id=@branch_id AND e.arrived_at_utc>=@from_utc AND e.arrived_at_utc<@to_utc AND e.status IN ('COMPLETED','SIGNED')) AS completedEncounterCount,
      (SELECT CONVERT(decimal(10,1),AVG(CONVERT(decimal(18,2),DATEDIFF(SECOND,e.arrived_at_utc,e.started_at_utc)/60.0)))
         FROM dbo.encounters e WHERE e.branch_id=@branch_id AND e.arrived_at_utc>=@from_utc AND e.arrived_at_utc<@to_utc
           AND e.started_at_utc IS NOT NULL AND e.started_at_utc>=e.arrived_at_utc) AS averageWaitMinutes,
      (SELECT TOP (1) CONVERT(decimal(10,1),PERCENTILE_CONT(0.9) WITHIN GROUP
           (ORDER BY DATEDIFF(SECOND,e.arrived_at_utc,e.started_at_utc)/60.0) OVER ())
         FROM dbo.encounters e WHERE e.branch_id=@branch_id AND e.arrived_at_utc>=@from_utc AND e.arrived_at_utc<@to_utc
           AND e.started_at_utc IS NOT NULL AND e.started_at_utc>=e.arrived_at_utc) AS p90WaitMinutes,
      (SELECT COUNT_BIG(*) FROM dbo.encounters e WHERE e.branch_id=@branch_id AND e.arrived_at_utc>=@from_utc
           AND e.arrived_at_utc<@to_utc AND e.encounter_source='WALK_IN') AS walkInEncounterCount;

    ;WITH report_dates AS
    (
      SELECT DISTINCT CONVERT(date,(a.scheduled_start_utc AT TIME ZONE 'UTC') AT TIME ZONE @timezone) AS report_date
      FROM dbo.appointments a WHERE a.branch_id=@branch_id AND a.scheduled_start_utc>=@from_utc AND a.scheduled_start_utc<@to_utc
      UNION
      SELECT DISTINCT CONVERT(date,(e.arrived_at_utc AT TIME ZONE 'UTC') AT TIME ZONE @timezone)
      FROM dbo.encounters e WHERE e.branch_id=@branch_id AND e.arrived_at_utc>=@from_utc AND e.arrived_at_utc<@to_utc
    )
    SELECT d.report_date AS [date],
      (SELECT COUNT_BIG(*) FROM dbo.appointments a WHERE a.branch_id=@branch_id
        AND CONVERT(date,(a.scheduled_start_utc AT TIME ZONE 'UTC') AT TIME ZONE @timezone)=d.report_date) AS appointmentCount,
      (SELECT COUNT_BIG(*) FROM dbo.encounters e WHERE e.branch_id=@branch_id
        AND CONVERT(date,(e.arrived_at_utc AT TIME ZONE 'UTC') AT TIME ZONE @timezone)=d.report_date) AS arrivedCount,
      (SELECT COUNT_BIG(*) FROM dbo.encounters e WHERE e.branch_id=@branch_id AND e.status IN ('COMPLETED','SIGNED')
        AND CONVERT(date,(e.arrived_at_utc AT TIME ZONE 'UTC') AT TIME ZONE @timezone)=d.report_date) AS completedCount,
      (SELECT COUNT_BIG(*) FROM dbo.appointments a WHERE a.branch_id=@branch_id AND a.status='CANCELLED'
        AND CONVERT(date,(a.scheduled_start_utc AT TIME ZONE 'UTC') AT TIME ZONE @timezone)=d.report_date) AS cancelledCount,
      (SELECT COUNT_BIG(*) FROM dbo.appointments a WHERE a.branch_id=@branch_id AND a.status='NO_SHOW'
        AND CONVERT(date,(a.scheduled_start_utc AT TIME ZONE 'UTC') AT TIME ZONE @timezone)=d.report_date) AS noShowCount
    FROM report_dates d ORDER BY d.report_date;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_revenue_report
    @actor_user_id bigint,@branch_public_id uniqueidentifier,@from_date date,@to_date date
AS
BEGIN
    SET NOCOUNT ON;
    IF @from_date IS NULL OR @to_date IS NULL OR @to_date<@from_date OR DATEDIFF(DAY,@from_date,@to_date)>366
      THROW 54100,N'Khoảng báo cáo không hợp lệ hoặc vượt quá 366 ngày.',1;
    DECLARE @branch_id bigint,@timezone sysname,@from_utc datetime2(3),@to_utc datetime2(3);
    SELECT @branch_id=branch_id,@timezone=timezone_name FROM dbo.branches WHERE public_id=@branch_public_id AND is_active=1;
    IF @branch_id IS NULL THROW 54101,N'Không tìm thấy chi nhánh báo cáo.',1;
    EXEC dbo.sp_assert_permission @actor_user_id=@actor_user_id,@permission_code='REPORTS_VIEW',@branch_id=@branch_id;
    IF NOT EXISTS(
      SELECT 1 FROM dbo.user_roles ur JOIN dbo.roles r ON r.role_id=ur.role_id AND r.is_active=1
      LEFT JOIN dbo.role_permissions rp ON rp.role_id=r.role_id LEFT JOIN dbo.permissions p ON p.permission_id=rp.permission_id
      WHERE ur.user_id=@actor_user_id AND ur.is_active=1 AND ur.valid_from_utc<=SYSUTCDATETIME()
        AND (ur.valid_to_utc IS NULL OR ur.valid_to_utc>SYSUTCDATETIME()) AND (ur.branch_id IS NULL OR ur.branch_id=@branch_id)
        AND (r.role_code IN ('ADMIN','MANAGER') OR p.permission_code='BILLING_MANAGE'))
      THROW 54102,N'Không có quyền xem báo cáo doanh thu.',1;
    SET @from_utc=CONVERT(datetime2(3),(CONVERT(datetime2(0),@from_date) AT TIME ZONE @timezone) AT TIME ZONE 'UTC');
    SET @to_utc=CONVERT(datetime2(3),(CONVERT(datetime2(0),DATEADD(DAY,1,@to_date)) AT TIME ZONE @timezone) AT TIME ZONE 'UTC');

    DECLARE @invoiced decimal(19,2)=COALESCE((SELECT SUM(patient_payable_amount) FROM dbo.invoices
      WHERE branch_id=@branch_id AND status<>'VOID' AND issued_at_utc>=@from_utc AND issued_at_utc<@to_utc),0),
      @collected decimal(19,2)=COALESCE((SELECT SUM(amount) FROM dbo.payments
      WHERE branch_id=@branch_id AND status='SUCCEEDED' AND paid_at_utc>=@from_utc AND paid_at_utc<@to_utc),0),
      @refunded decimal(19,2)=COALESCE((SELECT SUM(r.amount) FROM dbo.payment_refunds r JOIN dbo.payments p ON p.payment_id=r.payment_id
      WHERE p.branch_id=@branch_id AND r.status='SUCCEEDED' AND r.refunded_at_utc>=@from_utc AND r.refunded_at_utc<@to_utc),0);
    SELECT @invoiced AS invoicedAmount,@collected AS collectedAmount,@refunded AS refundedAmount,
      CONVERT(decimal(19,2),@collected-@refunded) AS netCollectedAmount;

    ;WITH financial_events AS
    (
      SELECT CONVERT(date,(p.paid_at_utc AT TIME ZONE 'UTC') AT TIME ZONE @timezone) AS business_date,
        p.payment_method AS method,p.amount AS collected,CONVERT(decimal(19,2),0) AS refunded
      FROM dbo.payments p WHERE p.branch_id=@branch_id AND p.status='SUCCEEDED' AND p.paid_at_utc>=@from_utc AND p.paid_at_utc<@to_utc
      UNION ALL
      SELECT CONVERT(date,(r.refunded_at_utc AT TIME ZONE 'UTC') AT TIME ZONE @timezone),r.refund_method,
        CONVERT(decimal(19,2),0),r.amount
      FROM dbo.payment_refunds r JOIN dbo.payments p ON p.payment_id=r.payment_id
      WHERE p.branch_id=@branch_id AND r.status='SUCCEEDED' AND r.refunded_at_utc>=@from_utc AND r.refunded_at_utc<@to_utc
    )
    SELECT business_date AS [date],method,SUM(collected) AS collectedAmount,SUM(refunded) AS refundedAmount,
      CONVERT(decimal(19,2),SUM(collected)-SUM(refunded)) AS netCollectedAmount
    FROM financial_events GROUP BY business_date,method ORDER BY business_date,method;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_inventory_report
    @actor_user_id bigint,@branch_public_id uniqueidentifier,@from_date date,@to_date date
AS
BEGIN
    SET NOCOUNT ON;
    IF @from_date IS NULL OR @to_date IS NULL OR @to_date<@from_date OR DATEDIFF(DAY,@from_date,@to_date)>366
      THROW 54100,N'Khoảng báo cáo không hợp lệ hoặc vượt quá 366 ngày.',1;
    DECLARE @branch_id bigint,@timezone sysname,@from_utc datetime2(3),@to_utc datetime2(3),@business_date date;
    SELECT @branch_id=branch_id,@timezone=timezone_name FROM dbo.branches WHERE public_id=@branch_public_id AND is_active=1;
    IF @branch_id IS NULL THROW 54101,N'Không tìm thấy chi nhánh báo cáo.',1;
    EXEC dbo.sp_assert_permission @actor_user_id=@actor_user_id,@permission_code='REPORTS_VIEW',@branch_id=@branch_id;
    IF NOT EXISTS(
      SELECT 1 FROM dbo.user_roles ur JOIN dbo.roles r ON r.role_id=ur.role_id AND r.is_active=1
      LEFT JOIN dbo.role_permissions rp ON rp.role_id=r.role_id LEFT JOIN dbo.permissions p ON p.permission_id=rp.permission_id
      WHERE ur.user_id=@actor_user_id AND ur.is_active=1 AND ur.valid_from_utc<=SYSUTCDATETIME()
        AND (ur.valid_to_utc IS NULL OR ur.valid_to_utc>SYSUTCDATETIME()) AND (ur.branch_id IS NULL OR ur.branch_id=@branch_id)
        AND (r.role_code IN ('ADMIN','MANAGER') OR p.permission_code='INVENTORY_MANAGE'))
      THROW 54102,N'Không có quyền xem báo cáo sử dụng và tồn kho.',1;
    SET @from_utc=CONVERT(datetime2(3),(CONVERT(datetime2(0),@from_date) AT TIME ZONE @timezone) AT TIME ZONE 'UTC');
    SET @to_utc=CONVERT(datetime2(3),(CONVERT(datetime2(0),DATEADD(DAY,1,@to_date)) AT TIME ZONE @timezone) AT TIME ZONE 'UTC');
    SET @business_date=CONVERT(date,(SYSUTCDATETIME() AT TIME ZONE 'UTC') AT TIME ZONE @timezone);

    SELECT
      COALESCE((SELECT SUM(es.quantity) FROM dbo.encounter_services es JOIN dbo.encounters e ON e.encounter_id=es.encounter_id
        WHERE e.branch_id=@branch_id AND es.status='COMPLETED' AND es.performed_at_utc>=@from_utc AND es.performed_at_utc<@to_utc),0) AS serviceQuantity,
      COALESCE((SELECT SUM(di.quantity) FROM dbo.dispensation_items di JOIN dbo.dispensations d ON d.dispensation_id=di.dispensation_id
        WHERE d.branch_id=@branch_id AND di.dispensed_at_utc>=@from_utc AND di.dispensed_at_utc<@to_utc),0) AS medicineQuantity,
      (SELECT COUNT_BIG(*) FROM dbo.v_low_stock WHERE branch_id=@branch_id) AS lowStockCount,
      (SELECT COUNT_BIG(*) FROM dbo.v_expiring_medicine_batches WHERE branch_id=@branch_id AND expiry_date>=@business_date) AS expiringBatchCount;

    SELECT TOP (20) es.service_code_snapshot AS code,es.service_name_snapshot AS name,SUM(es.quantity) AS quantity,
      SUM(es.line_amount) AS amount FROM dbo.encounter_services es JOIN dbo.encounters e ON e.encounter_id=es.encounter_id
    WHERE e.branch_id=@branch_id AND es.status='COMPLETED' AND es.performed_at_utc>=@from_utc AND es.performed_at_utc<@to_utc
    GROUP BY es.service_code_snapshot,es.service_name_snapshot ORDER BY SUM(es.quantity) DESC,es.service_name_snapshot;

    SELECT TOP (20) m.medicine_code AS code,pi.medicine_name_snapshot AS name,SUM(di.quantity) AS quantity,
      SUM(di.line_amount) AS amount FROM dbo.dispensation_items di
    JOIN dbo.dispensations d ON d.dispensation_id=di.dispensation_id
    JOIN dbo.prescription_items pi ON pi.prescription_item_id=di.prescription_item_id
    JOIN dbo.medicines m ON m.medicine_id=pi.medicine_id
    WHERE d.branch_id=@branch_id AND di.dispensed_at_utc>=@from_utc AND di.dispensed_at_utc<@to_utc
    GROUP BY m.medicine_code,pi.medicine_name_snapshot ORDER BY SUM(di.quantity) DESC,pi.medicine_name_snapshot;

    SELECT medicine_code AS code,generic_name AS name,available_quantity AS availableQuantity,reorder_level AS reorderLevel
    FROM dbo.v_low_stock WHERE branch_id=@branch_id ORDER BY available_quantity,generic_name;

    SELECT medicine_code AS medicineCode,generic_name AS medicineName,batch_number AS batchNumber,expiry_date AS expiryDate,
      available_quantity AS availableQuantity,DATEDIFF(DAY,@business_date,expiry_date) AS daysToExpiry
    FROM dbo.v_expiring_medicine_batches WHERE branch_id=@branch_id AND expiry_date>=@business_date
    ORDER BY expiry_date,generic_name,batch_number;
END;
GO

/*=============================================================================
  SLICE 15: OUTBOX PUBLISHER VÀ THÔNG BÁO LỊCH HẸN
=============================================================================*/

CREATE OR ALTER PROCEDURE dbo.sp_schedule_appointment_reminders
    @request_id uniqueidentifier,
    @lead_minutes int=1440,
    @scheduled_count int OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF IS_MEMBER(N'clinic_job_executor')<>1 AND IS_SRVROLEMEMBER(N'sysadmin')<>1
      THROW 54200,N'Chỉ Scheduler Worker được lập lịch reminder.',1;
    IF @request_id IS NULL OR @lead_minutes<15 OR @lead_minutes>10080
      THROW 54201,N'Cấu hình reminder không hợp lệ.',1;
    SET @scheduled_count=0;
    BEGIN TRY
      EXEC sys.sp_set_session_context @key=N'request_id',@value=@request_id;
      BEGIN TRANSACTION;
      DECLARE @lock_result int;
      EXEC @lock_result=sys.sp_getapplock @Resource=N'appointment-reminder-scheduler',@LockMode='Exclusive',
        @LockOwner='Transaction',@LockTimeout=5000;
      IF @lock_result<0 THROW 54202,N'Không lấy được khóa lập lịch reminder.',1;
      DECLARE @now datetime2(3)=SYSUTCDATETIME();
      DECLARE @due TABLE(event_id uniqueidentifier NOT NULL,appointment_id bigint NOT NULL,
        appointment_public_id uniqueidentifier NOT NULL,scheduled_start_utc datetime2(3) NOT NULL,
        dedupe_key varchar(200) NOT NULL);
      INSERT @due(event_id,appointment_id,appointment_public_id,scheduled_start_utc,dedupe_key)
      SELECT NEWID(),a.appointment_id,a.public_id,a.scheduled_start_utc,
        CONCAT('APPOINTMENT_REMINDER:',@lead_minutes,':',CONVERT(varchar(36),a.public_id),':',
          CONVERT(varchar(33),a.scheduled_start_utc,126))
      FROM dbo.appointments a WITH (UPDLOCK,HOLDLOCK)
      JOIN dbo.patients p ON p.patient_id=a.patient_id AND p.status='ACTIVE'
      WHERE a.status='CONFIRMED' AND a.scheduled_start_utc>@now
        AND a.scheduled_start_utc<=DATEADD(MINUTE,@lead_minutes,@now)
        AND (NULLIF(LTRIM(RTRIM(p.email)),'') IS NOT NULL OR NULLIF(LTRIM(RTRIM(p.phone)),'') IS NOT NULL)
        AND NOT EXISTS(SELECT 1 FROM dbo.outbox_events oe WITH (UPDLOCK,HOLDLOCK)
          WHERE oe.dedupe_key=CONCAT('APPOINTMENT_REMINDER:',@lead_minutes,':',CONVERT(varchar(36),a.public_id),':',
            CONVERT(varchar(33),a.scheduled_start_utc,126)));

      INSERT dbo.outbox_events(event_id,aggregate_type,aggregate_id,event_type,payload_json,
        schema_version,producer,correlation_id,dedupe_key,next_attempt_at_utc)
      SELECT d.event_id,'APPOINTMENT',CONVERT(varchar(36),d.appointment_public_id),'APPOINTMENT_REMINDER_DUE',
        CONCAT(N'{"appointmentPublicId":"',CONVERT(varchar(36),d.appointment_public_id),
          N'","scheduledStartUtc":"',CONVERT(varchar(33),d.scheduled_start_utc,126),N'","leadMinutes":',@lead_minutes,N'}'),
        1,'scheduler-worker',@request_id,d.dedupe_key,@now
      FROM @due d;
      SET @scheduled_count=@@ROWCOUNT;
      IF @scheduled_count>0
      BEGIN
        DECLARE @audit_json nvarchar(max)=CONCAT(N'{"scheduledCount":',@scheduled_count,
          N',"leadMinutes":',@lead_minutes,N'}');
        EXEC dbo.sp_write_audit NULL,NULL,'APPOINTMENT_REMINDERS_SCHEDULED','SYSTEM_JOB',
          'APPOINTMENT_REMINDER_WORKER',NULL,@audit_json;
      END;
      COMMIT TRANSACTION;
      EXEC sys.sp_set_session_context @key=N'request_id',@value=NULL;
    END TRY
    BEGIN CATCH
      IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
      EXEC sys.sp_set_session_context @key=N'request_id',@value=NULL;
      THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_claim_outbox_events
    @worker_id uniqueidentifier,
    @batch_size int=20,
    @lease_seconds int=60
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF IS_MEMBER(N'clinic_job_executor')<>1 AND IS_SRVROLEMEMBER(N'sysadmin')<>1
      THROW 54200,N'Chỉ Scheduler Worker được claim outbox.',1;
    IF @worker_id IS NULL OR @batch_size NOT BETWEEN 1 AND 100 OR @lease_seconds NOT BETWEEN 10 AND 600
      THROW 54201,N'Cấu hình claim outbox không hợp lệ.',1;
    DECLARE @now datetime2(3)=SYSUTCDATETIME();
    BEGIN TRANSACTION;
    ;WITH candidates AS
    (
      SELECT TOP (@batch_size) * FROM dbo.outbox_events WITH (UPDLOCK,READPAST,ROWLOCK)
      WHERE published_at_utc IS NULL AND dead_lettered_at_utc IS NULL
        AND next_attempt_at_utc<=@now AND (locked_until_utc IS NULL OR locked_until_utc<@now)
      ORDER BY outbox_event_id
    )
    UPDATE candidates SET locked_by=@worker_id,locked_until_utc=DATEADD(SECOND,@lease_seconds,@now),
      attempt_count=attempt_count+1
    OUTPUT inserted.event_id AS eventId,inserted.event_type AS eventType,
      inserted.schema_version AS schemaVersion,inserted.producer,inserted.aggregate_type AS aggregateType,
      inserted.aggregate_id AS aggregateId,inserted.occurred_at_utc AS occurredAtUtc,
      inserted.correlation_id AS correlationId,inserted.causation_id AS causationId,
      inserted.payload_json AS payloadJson,inserted.attempt_count AS attemptCount;
    COMMIT TRANSACTION;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_complete_outbox_event
    @worker_id uniqueidentifier,
    @event_id uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    IF IS_MEMBER(N'clinic_job_executor')<>1 AND IS_SRVROLEMEMBER(N'sysadmin')<>1
      THROW 54200,N'Chỉ Scheduler Worker được hoàn tất outbox.',1;
    UPDATE dbo.outbox_events SET published_at_utc=SYSUTCDATETIME(),locked_by=NULL,locked_until_utc=NULL,
      last_error=NULL WHERE event_id=@event_id AND locked_by=@worker_id
      AND published_at_utc IS NULL AND dead_lettered_at_utc IS NULL;
    IF @@ROWCOUNT<>1 THROW 54203,N'Lease outbox không còn thuộc worker.',1;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_fail_outbox_event
    @worker_id uniqueidentifier,
    @event_id uniqueidentifier,
    @error_message nvarchar(1000),
    @max_attempts int=5,
    @retry_base_seconds int=15,
    @dead_lettered bit OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF IS_MEMBER(N'clinic_job_executor')<>1 AND IS_SRVROLEMEMBER(N'sysadmin')<>1
      THROW 54200,N'Chỉ Scheduler Worker được fail outbox.',1;
    IF @max_attempts NOT BETWEEN 2 AND 20 OR @retry_base_seconds NOT BETWEEN 1 AND 3600
      OR NULLIF(LTRIM(RTRIM(@error_message)),N'') IS NULL THROW 54201,N'Cấu hình retry outbox không hợp lệ.',1;
    SET @dead_lettered=0;
    BEGIN TRANSACTION;
    DECLARE @attempt smallint;
    SELECT @attempt=attempt_count FROM dbo.outbox_events WITH (UPDLOCK,HOLDLOCK)
      WHERE event_id=@event_id AND locked_by=@worker_id AND published_at_utc IS NULL AND dead_lettered_at_utc IS NULL;
    IF @attempt IS NULL
    BEGIN
      ROLLBACK TRANSACTION;
      THROW 54203,N'Lease outbox không còn thuộc worker.',1;
    END;
    IF @attempt>=@max_attempts
    BEGIN
      UPDATE dbo.outbox_events SET dead_lettered_at_utc=SYSUTCDATETIME(),last_error=LEFT(@error_message,1000),
        locked_by=NULL,locked_until_utc=NULL WHERE event_id=@event_id;
      SET @dead_lettered=1;
    END
    ELSE
    BEGIN
      DECLARE @delay int=CONVERT(int,POWER(CONVERT(float,2),@attempt-1)*@retry_base_seconds);
      IF @delay>3600 SET @delay=3600;
      UPDATE dbo.outbox_events SET next_attempt_at_utc=DATEADD(SECOND,@delay,SYSUTCDATETIME()),
        last_error=LEFT(@error_message,1000),locked_by=NULL,locked_until_utc=NULL WHERE event_id=@event_id;
    END;
    COMMIT TRANSACTION;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_materialize_appointment_notification
    @worker_id uniqueidentifier,
    @event_id uniqueidentifier,
    @notification_count int OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF IS_MEMBER(N'clinic_job_executor')<>1 AND IS_SRVROLEMEMBER(N'sysadmin')<>1
      THROW 54200,N'Chỉ Scheduler Worker được tạo notification từ outbox.',1;
    SET @notification_count=0;
    DECLARE @event_type varchar(100),@aggregate_id varchar(100),@event_payload nvarchar(max);
    DECLARE @appointment_public_id uniqueidentifier=TRY_CONVERT(uniqueidentifier,@aggregate_id),
      @appointment_id bigint,@patient_id bigint,@appointment_code varchar(40),@status varchar(20),
      @scheduled_start datetime2(3),@timezone sysname,@branch_name nvarchar(200),
      @service_name nvarchar(200),@doctor_name nvarchar(200),@patient_email varchar(254),
      @patient_phone varchar(20),@user_id bigint;
    BEGIN TRY
    BEGIN TRANSACTION;
    SELECT @event_type=event_type,@aggregate_id=aggregate_id,@event_payload=payload_json
    FROM dbo.outbox_events WITH (UPDLOCK,HOLDLOCK) WHERE event_id=@event_id AND locked_by=@worker_id
      AND published_at_utc IS NULL AND dead_lettered_at_utc IS NULL;
    IF @event_type IS NULL THROW 54203,N'Lease outbox không còn thuộc worker.',1;
    IF @event_type NOT IN ('APPOINTMENT_CREATED','APPOINTMENT_CONFIRMED','APPOINTMENT_RESCHEDULED',
      'APPOINTMENT_CANCELLED','APPOINTMENT_EXPIRED','APPOINTMENT_REMINDER_DUE')
    BEGIN COMMIT TRANSACTION; RETURN; END;
    SET @appointment_public_id=TRY_CONVERT(uniqueidentifier,@aggregate_id);
    SELECT @appointment_id=a.appointment_id,@patient_id=a.patient_id,@appointment_code=a.appointment_code,
      @status=a.status,@scheduled_start=a.scheduled_start_utc,@timezone=b.timezone_name,@branch_name=b.branch_name,
      @service_name=s.service_name,@doctor_name=e.full_name,@patient_email=p.email,@patient_phone=p.phone
    FROM dbo.appointments a WITH (UPDLOCK,HOLDLOCK) JOIN dbo.patients p ON p.patient_id=a.patient_id
    JOIN dbo.branches b ON b.branch_id=a.branch_id JOIN dbo.services s ON s.service_id=a.service_id
    JOIN dbo.doctors d ON d.doctor_id=a.doctor_id JOIN dbo.employees e ON e.employee_id=d.employee_id
    WHERE a.public_id=@appointment_public_id;
    IF @appointment_id IS NULL BEGIN COMMIT TRANSACTION; RETURN; END;
    SELECT TOP(1) @user_id=upa.user_id FROM dbo.user_patient_access upa JOIN dbo.users u ON u.user_id=upa.user_id
    WHERE upa.patient_id=@patient_id AND upa.status='ACTIVE' AND u.status='ACTIVE' AND u.deleted_at_utc IS NULL
    ORDER BY CASE upa.relationship_type WHEN 'SELF' THEN 0 ELSE 1 END,upa.user_patient_access_id;

    IF @event_type IN ('APPOINTMENT_RESCHEDULED','APPOINTMENT_CANCELLED','APPOINTMENT_EXPIRED')
      UPDATE n SET status='CANCELLED',locked_by=NULL,locked_until_utc=NULL,last_error=N'Lịch hẹn đã thay đổi trạng thái.'
      FROM dbo.notifications n JOIN dbo.outbox_events reminder ON reminder.event_id=n.source_event_id
      WHERE reminder.aggregate_id=@aggregate_id AND reminder.event_type='APPOINTMENT_REMINDER_DUE' AND n.status='PENDING';

    IF @event_type='APPOINTMENT_REMINDER_DUE'
    BEGIN
      DECLARE @event_start datetime2(3)=TRY_CONVERT(datetime2(3),JSON_VALUE(@event_payload,'$.scheduledStartUtc'));
      IF @status<>'CONFIRMED' OR @event_start IS NULL OR @event_start<>@scheduled_start
      BEGIN COMMIT TRANSACTION; RETURN; END;
    END;
    IF @event_type='APPOINTMENT_CREATED' AND @status IN ('CANCELLED','EXPIRED')
    BEGIN COMMIT TRANSACTION; RETURN; END;

    DECLARE @channel varchar(20),@recipient nvarchar(254);
    IF NULLIF(LTRIM(RTRIM(@patient_email)),'') IS NOT NULL
      SELECT @channel='EMAIL',@recipient=@patient_email;
    ELSE IF NULLIF(LTRIM(RTRIM(@patient_phone)),'') IS NOT NULL
      SELECT @channel='SMS',@recipient=@patient_phone;
    ELSE BEGIN COMMIT TRANSACTION; RETURN; END;

    DECLARE @template varchar(50)=CASE @event_type
      WHEN 'APPOINTMENT_CREATED' THEN 'APPOINTMENT_CREATED'
      WHEN 'APPOINTMENT_CONFIRMED' THEN 'APPOINTMENT_CONFIRMED'
      WHEN 'APPOINTMENT_RESCHEDULED' THEN 'APPOINTMENT_RESCHEDULED'
      WHEN 'APPOINTMENT_CANCELLED' THEN 'APPOINTMENT_CANCELLED'
      WHEN 'APPOINTMENT_EXPIRED' THEN 'APPOINTMENT_EXPIRED'
      ELSE 'APPOINTMENT_REMINDER' END,
      @local_time nvarchar(30)=CONVERT(nvarchar(16),CONVERT(datetime2(0),
        (@scheduled_start AT TIME ZONE 'UTC') AT TIME ZONE @timezone),120),
      @subject nvarchar(300),@body nvarchar(max);
    SET @subject=CASE @event_type
      WHEN 'APPOINTMENT_CREATED' THEN N'Đã tiếp nhận yêu cầu đặt lịch'
      WHEN 'APPOINTMENT_CONFIRMED' THEN N'Lịch hẹn đã được xác nhận'
      WHEN 'APPOINTMENT_RESCHEDULED' THEN N'Lịch hẹn đã được thay đổi'
      WHEN 'APPOINTMENT_CANCELLED' THEN N'Lịch hẹn đã được hủy'
      WHEN 'APPOINTMENT_EXPIRED' THEN N'Yêu cầu đặt lịch đã hết hạn'
      ELSE N'Nhắc lịch khám sắp tới' END;
    SET @body=CASE @event_type
      WHEN 'APPOINTMENT_CANCELLED' THEN CONCAT(N'Lịch hẹn ',@appointment_code,N' tại ',@branch_name,N' đã được hủy.')
      WHEN 'APPOINTMENT_EXPIRED' THEN CONCAT(N'Yêu cầu đặt lịch ',@appointment_code,N' đã hết hạn. Vui lòng đặt lại nếu vẫn có nhu cầu.')
      WHEN 'APPOINTMENT_RESCHEDULED' THEN CONCAT(N'Lịch hẹn ',@appointment_code,N' đã thay đổi. Thời gian hiện tại: ',@local_time,N'.')
      ELSE CONCAT(CASE WHEN @event_type='APPOINTMENT_REMINDER_DUE' THEN N'Nhắc lịch ' ELSE N'Lịch hẹn ' END,
        @appointment_code,N' tại ',@branch_name,N', lúc ',@local_time,N', dịch vụ ',@service_name,
        N', bác sĩ ',@doctor_name,N'.') END;
    DECLARE @dedupe varchar(200)=CONCAT('OUTBOX_EVENT:',CONVERT(varchar(36),@event_id));
    IF NOT EXISTS(SELECT 1 FROM dbo.notifications WITH (UPDLOCK,HOLDLOCK) WHERE dedupe_key=@dedupe)
    BEGIN
      INSERT dbo.notifications(user_id,patient_id,channel,template_code,recipient,subject,body,payload_json,
        source_event_id,dedupe_key,status,scheduled_at_utc,next_attempt_at_utc)
      VALUES(@user_id,@patient_id,@channel,@template,@recipient,@subject,@body,
        CONCAT(N'{"appointmentPublicId":"',CONVERT(varchar(36),@appointment_public_id),N'"}'),
        @event_id,@dedupe,'PENDING',SYSUTCDATETIME(),SYSUTCDATETIME());
      SET @notification_count=1;
    END;
    COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
      IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
      THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_claim_notifications
    @worker_id uniqueidentifier,
    @batch_size int=20,
    @lease_seconds int=60
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF IS_MEMBER(N'clinic_job_executor')<>1 AND IS_SRVROLEMEMBER(N'sysadmin')<>1
      THROW 54200,N'Chỉ Scheduler Worker được claim notification.',1;
    IF @worker_id IS NULL OR @batch_size NOT BETWEEN 1 AND 100 OR @lease_seconds NOT BETWEEN 10 AND 600
      THROW 54201,N'Cấu hình claim notification không hợp lệ.',1;
    DECLARE @now datetime2(3)=SYSUTCDATETIME();
    BEGIN TRANSACTION;
    ;WITH candidates AS
    (
      SELECT TOP (@batch_size) * FROM dbo.notifications WITH (UPDLOCK,READPAST,ROWLOCK)
      WHERE status IN ('PENDING','PROCESSING') AND dead_lettered_at_utc IS NULL
        AND scheduled_at_utc<=@now AND next_attempt_at_utc<=@now
        AND (locked_until_utc IS NULL OR locked_until_utc<@now)
      ORDER BY notification_id
    )
    UPDATE candidates SET status='PROCESSING',locked_by=@worker_id,
      locked_until_utc=DATEADD(SECOND,@lease_seconds,@now),retry_count=retry_count+1
    OUTPUT inserted.public_id AS notificationId,inserted.channel,inserted.template_code AS templateCode,
      inserted.recipient,inserted.subject,inserted.body,inserted.payload_json AS payloadJson,
      inserted.scheduled_at_utc AS scheduledAtUtc,inserted.retry_count AS attemptCount;
    COMMIT TRANSACTION;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_complete_notification
    @worker_id uniqueidentifier,
    @notification_id uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    IF IS_MEMBER(N'clinic_job_executor')<>1 AND IS_SRVROLEMEMBER(N'sysadmin')<>1
      THROW 54200,N'Chỉ Scheduler Worker được hoàn tất notification.',1;
    UPDATE dbo.notifications SET status='SENT',sent_at_utc=SYSUTCDATETIME(),locked_by=NULL,locked_until_utc=NULL,
      last_error=NULL WHERE public_id=@notification_id AND locked_by=@worker_id
      AND status='PROCESSING' AND dead_lettered_at_utc IS NULL;
    IF @@ROWCOUNT<>1 THROW 54203,N'Lease notification không còn thuộc worker.',1;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_fail_notification
    @worker_id uniqueidentifier,
    @notification_id uniqueidentifier,
    @error_message nvarchar(1000),
    @max_attempts int=5,
    @retry_base_seconds int=15,
    @dead_lettered bit OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF IS_MEMBER(N'clinic_job_executor')<>1 AND IS_SRVROLEMEMBER(N'sysadmin')<>1
      THROW 54200,N'Chỉ Scheduler Worker được fail notification.',1;
    IF @max_attempts NOT BETWEEN 2 AND 20 OR @retry_base_seconds NOT BETWEEN 1 AND 3600
      OR NULLIF(LTRIM(RTRIM(@error_message)),N'') IS NULL THROW 54201,N'Cấu hình retry notification không hợp lệ.',1;
    SET @dead_lettered=0;
    BEGIN TRANSACTION;
    DECLARE @attempt smallint;
    SELECT @attempt=retry_count FROM dbo.notifications WITH (UPDLOCK,HOLDLOCK)
      WHERE public_id=@notification_id AND locked_by=@worker_id AND status='PROCESSING' AND dead_lettered_at_utc IS NULL;
    IF @attempt IS NULL
    BEGIN
      ROLLBACK TRANSACTION;
      THROW 54203,N'Lease notification không còn thuộc worker.',1;
    END;
    IF @attempt>=@max_attempts
    BEGIN
      UPDATE dbo.notifications SET status='FAILED',dead_lettered_at_utc=SYSUTCDATETIME(),
        last_error=LEFT(@error_message,1000),locked_by=NULL,locked_until_utc=NULL WHERE public_id=@notification_id;
      SET @dead_lettered=1;
    END
    ELSE
    BEGIN
      DECLARE @delay int=CONVERT(int,POWER(CONVERT(float,2),@attempt-1)*@retry_base_seconds);
      IF @delay>3600 SET @delay=3600;
      UPDATE dbo.notifications SET status='PENDING',next_attempt_at_utc=DATEADD(SECOND,@delay,SYSUTCDATETIME()),
        last_error=LEFT(@error_message,1000),locked_by=NULL,locked_until_utc=NULL WHERE public_id=@notification_id;
    END;
    COMMIT TRANSACTION;
END;
GO

/*=============================================================================
  18A. PHIẾU ĐẾN QUẦY VÀ ĐĂNG KÝ KHÁM
=============================================================================*/

CREATE OR ALTER PROCEDURE dbo.sp_clinic_issue_arrival
    @actor_user_id bigint,
    @branch_public_id uniqueidentifier,
    @appointment_public_id uniqueidentifier=NULL,
    @display_name nvarchar(200)=NULL,
    @identity_last4 varchar(4)=NULL,
    @idempotency_key uniqueidentifier,
    @arrival_public_id uniqueidentifier OUTPUT,
    @display_number varchar(20) OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @branch_id bigint=(SELECT branch_id FROM dbo.branches WHERE public_id=@branch_public_id AND is_active=1),
            @business_date date,@appointment_id bigint,@patient_id bigint,@slot_date date,
            @appointment_status varchar(20),@saved_last4 varchar(4),
            @scheduled_start datetime2(3),@scheduled_end datetime2(3),
            @early_minutes smallint,@late_minutes smallint;
    IF @branch_id IS NULL THROW 53810,N'Chi nhánh không tồn tại.',1;
    EXEC dbo.sp_assert_permission @actor_user_id,'QUEUE_MANAGE',@branch_id;
    EXEC dbo.sp_get_branch_business_date @branch_id,NULL,@business_date OUTPUT;
    DECLARE @requested_name nvarchar(200)=NULLIF(LTRIM(RTRIM(@display_name)),N'');
    SET @display_name=@requested_name;
    IF @identity_last4 IS NOT NULL AND (LEN(@identity_last4)<>4 OR @identity_last4 LIKE '%[^0-9]%')
        THROW 53810,N'Bốn số cuối giấy tờ không hợp lệ.',1;
    DECLARE @existing_hash binary(32),@existing_appointment_id bigint;
    SELECT @existing_hash=request_hash,@arrival_public_id=public_id,
           @display_number=display_number,@existing_appointment_id=appointment_id
    FROM dbo.reception_arrivals WHERE idempotency_key=@idempotency_key;
    IF @existing_hash IS NOT NULL
    BEGIN
        IF @appointment_public_id IS NOT NULL
        BEGIN
            SELECT @appointment_id=a.appointment_id
            FROM dbo.appointments a
            WHERE a.public_id=@appointment_public_id AND a.branch_id=@branch_id;
        END;
        DECLARE @retry_hash binary(32)=HASHBYTES('SHA2_256',CONCAT(@branch_public_id,'|',
            COALESCE(CONVERT(varchar(36),@appointment_public_id),N''),'|',@requested_name,'|',COALESCE(@identity_last4,'')));
        IF @existing_hash<>@retry_hash OR
           COALESCE(@existing_appointment_id,-1)<>COALESCE(@appointment_id,-1)
            THROW 53814,N'Khóa phát số đã dùng với dữ liệu khác.',1;
        RETURN;
    END;
    IF @appointment_public_id IS NOT NULL
    BEGIN
        SELECT @appointment_id=a.appointment_id,@patient_id=a.patient_id,@display_name=p.full_name,
               @appointment_status=a.status,@slot_date=s.service_date_local,
               @saved_last4=RIGHT(p.national_id_normalized,4),
               @scheduled_start=a.scheduled_start_utc,@scheduled_end=a.scheduled_end_utc,
               @early_minutes=b.check_in_early_minutes,@late_minutes=b.check_in_late_minutes
        FROM dbo.appointments a JOIN dbo.appointment_slots s ON s.slot_id=a.slot_id
        JOIN dbo.patients p ON p.patient_id=a.patient_id
        JOIN dbo.branches b ON b.branch_id=a.branch_id
        WHERE a.public_id=@appointment_public_id AND a.branch_id=@branch_id;
        IF @appointment_id IS NULL OR @appointment_status<>'CONFIRMED' OR @slot_date<>@business_date
            THROW 53811,N'Lịch hẹn không được tiếp nhận trong ngày này.',1;
        IF SYSUTCDATETIME()<DATEADD(MINUTE,-@early_minutes,@scheduled_start)
            THROW 53209,N'Bệnh nhân đến quá sớm so với cửa sổ check-in.',1;
        IF SYSUTCDATETIME()>DATEADD(MINUTE,@late_minutes,@scheduled_end)
            THROW 53210,N'Đã quá cửa sổ check-in; cần xử lý ngoại lệ tại quầy.',1;
        IF @saved_last4 IS NOT NULL AND @saved_last4<>@identity_last4
            THROW 53813,N'Giấy tờ không khớp hồ sơ trong lịch hẹn.',1;
    END
    ELSE IF LEN(COALESCE(@display_name,N''))<2
        THROW 53810,N'Nhập tên người đến trực tiếp trước khi phát số.',1;
    DECLARE @request_hash binary(32)=HASHBYTES('SHA2_256',CONCAT(@branch_public_id,'|',
        COALESCE(CONVERT(varchar(36),@appointment_public_id),N''),'|',@requested_name,'|',COALESCE(@identity_last4,'')));
    BEGIN TRY
      BEGIN TRANSACTION;
      DECLARE @old_hash binary(32);
      SELECT @old_hash=request_hash,@arrival_public_id=public_id,@display_number=display_number
      FROM dbo.reception_arrivals WITH (UPDLOCK,HOLDLOCK) WHERE idempotency_key=@idempotency_key;
      IF @old_hash IS NOT NULL
      BEGIN
          IF @old_hash<>@request_hash THROW 53814,N'Khóa phát số đã dùng với dữ liệu khác.',1;
          COMMIT TRANSACTION; RETURN;
      END;
      IF @appointment_id IS NOT NULL AND EXISTS
          (SELECT 1 FROM dbo.reception_arrivals WITH (UPDLOCK,HOLDLOCK)
           WHERE appointment_id=@appointment_id AND status<>'CANCELLED')
          THROW 53815,N'Lịch hẹn đã được phát số tại quầy.',1;
      DECLARE @lock_result int,@resource nvarchar(255)=CONCAT(N'queue:',@branch_id,N':',
          CONVERT(char(8),@business_date,112),N':GENERAL');
      EXEC @lock_result=sys.sp_getapplock @Resource=@resource,@LockMode='Exclusive',
          @LockOwner='Transaction',@LockTimeout=10000;
      IF @lock_result<0 THROW 53816,N'Không thể khóa bộ cấp số.',1;
      DECLARE @session_id bigint,@prefix varchar(10)='A';
      SELECT @session_id=queue_session_id,@prefix=prefix FROM dbo.queue_sessions WITH (UPDLOCK,HOLDLOCK)
      WHERE branch_id=@branch_id AND queue_date_local=@business_date AND queue_type='GENERAL';
      IF @session_id IS NULL
      BEGIN
          INSERT dbo.queue_sessions(branch_id,queue_date_local,queue_type,prefix,last_number,status)
          VALUES(@branch_id,@business_date,'GENERAL','A',0,'OPEN');
          SET @session_id=SCOPE_IDENTITY();
      END;
      IF EXISTS (SELECT 1 FROM dbo.queue_sessions WHERE queue_session_id=@session_id AND status='CLOSED')
          THROW 53817,N'Phiên hàng đợi đã kết ca.',1;
      DECLARE @number_output TABLE(queue_number int);
      UPDATE dbo.queue_sessions WITH (UPDLOCK,HOLDLOCK) SET last_number=last_number+1
          OUTPUT inserted.last_number INTO @number_output(queue_number) WHERE queue_session_id=@session_id;
       DECLARE @number int=(SELECT queue_number FROM @number_output),
               @arrival_channel varchar(10)=CASE WHEN @appointment_id IS NULL THEN 'DIRECT' ELSE 'ONLINE' END,
               @channel_number int,@call_order bigint;
       DECLARE @lane_lock_result int,@lane_resource nvarchar(255)=CONCAT(N'arrival-call:',@branch_id,N':',@business_date,N':',@arrival_channel);
       EXEC @lane_lock_result=sys.sp_getapplock @Resource=@lane_resource,@LockMode='Exclusive',
           @LockOwner='Transaction',@LockTimeout=10000;
       IF @lane_lock_result<0 THROW 53816,N'Không thể khóa hàng chờ quầy.',1;
       SELECT @channel_number=COALESCE(MAX(channel_number),0)+1,
              @call_order=COALESCE(MAX(call_order),0)+1 FROM dbo.reception_arrivals WITH (UPDLOCK,HOLDLOCK)
       WHERE queue_session_id=@session_id AND arrival_channel=@arrival_channel;
       SET @display_number=CONCAT(CASE WHEN @arrival_channel='DIRECT' THEN 'D' ELSE 'H' END,
           RIGHT('0000'+CONVERT(varchar(10),@channel_number),4));
       INSERT dbo.reception_arrivals(queue_session_id,queue_number,arrival_channel,channel_number,call_order,display_number,appointment_id,
          patient_id,display_name,identity_last4,idempotency_key,request_hash,created_by_user_id)
       VALUES(@session_id,@number,@arrival_channel,@channel_number,@call_order,@display_number,@appointment_id,@patient_id,@display_name,
          @identity_last4,@idempotency_key,@request_hash,@actor_user_id);
      SELECT @arrival_public_id=public_id FROM dbo.reception_arrivals WHERE arrival_id=SCOPE_IDENTITY();
      DECLARE @arrival_entity varchar(100)=CONVERT(varchar(36),@arrival_public_id);
      EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'RECEPTION_ARRIVAL_ISSUED',
          'RECEPTION_ARRIVAL',@arrival_entity;
      COMMIT TRANSACTION;
    END TRY BEGIN CATCH IF XACT_STATE()<>0 ROLLBACK TRANSACTION; THROW; END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_get_arrivals
    @actor_user_id bigint,@branch_public_id uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @branch_id bigint=(SELECT branch_id FROM dbo.branches WHERE public_id=@branch_public_id AND is_active=1),
            @business_date date;
    IF @branch_id IS NULL THROW 53810,N'Chi nhánh không tồn tại.',1;
    EXEC dbo.sp_assert_permission @actor_user_id,'QUEUE_MANAGE',@branch_id;
    EXEC dbo.sp_get_branch_business_date @branch_id,NULL,@business_date OUTPUT;
     SELECT CONVERT(varchar(36),ra.public_id) AS publicId,ra.display_number AS displayNumber,
            ra.arrival_channel AS arrivalChannel,ra.call_count AS callCount,
           ra.display_name AS displayName,ra.identity_last4 AS identityLast4,ra.status,
           ra.arrived_at_utc AS arrivedAtUtc,ra.called_at_utc AS calledAtUtc,
           ra.registered_at_utc AS registeredAtUtc,
           CONVERT(varchar(36),a.public_id) AS appointmentPublicId,a.appointment_code AS appointmentCode,
           CONVERT(varchar(36),p.public_id) AS patientPublicId,
           CONVERT(varchar(36),e.public_id) AS encounterPublicId,
           a.scheduled_start_utc AS scheduledStartUtc,
           d_emp.full_name AS doctorName,r.room_name AS roomName,
           pay.payment_number AS paymentNumber,CONVERT(varchar(30),pay.amount) AS paymentAmount
    FROM dbo.reception_arrivals ra JOIN dbo.queue_sessions qs ON qs.queue_session_id=ra.queue_session_id
    LEFT JOIN dbo.appointments a ON a.appointment_id=ra.appointment_id
    LEFT JOIN dbo.patients p ON p.patient_id=ra.patient_id
    LEFT JOIN dbo.encounters e ON e.encounter_id=ra.encounter_id
    LEFT JOIN dbo.doctors d ON d.doctor_id=e.attending_doctor_id
    LEFT JOIN dbo.employees d_emp ON d_emp.employee_id=d.employee_id
    LEFT JOIN dbo.rooms r ON r.room_id=e.room_id
    LEFT JOIN dbo.registration_prepayments rp ON rp.arrival_id=ra.arrival_id
    LEFT JOIN dbo.payments pay ON pay.payment_id=rp.payment_id
    WHERE qs.branch_id=@branch_id AND qs.queue_date_local=@business_date AND ra.status<>'CANCELLED'
     ORDER BY ra.arrival_channel,CASE ra.status WHEN 'WAITING' THEN 0 WHEN 'CALLED' THEN 1 ELSE 2 END,
              ra.call_order,ra.queue_number;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_call_next_arrival
    @actor_user_id bigint,@branch_public_id uniqueidentifier,@arrival_channel varchar(10)='DIRECT',
    @arrival_public_id uniqueidentifier OUTPUT,@display_number varchar(20) OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @branch_id bigint=(SELECT branch_id FROM dbo.branches WHERE public_id=@branch_public_id AND is_active=1),
            @business_date date;
    IF @branch_id IS NULL THROW 53810,N'Chi nhánh không tồn tại.',1;
    IF @arrival_channel NOT IN ('DIRECT','ONLINE') THROW 53810,N'Quầy tiếp nhận không hợp lệ.',1;
    EXEC dbo.sp_assert_permission @actor_user_id,'QUEUE_MANAGE',@branch_id;
    EXEC dbo.sp_get_branch_business_date @branch_id,NULL,@business_date OUTPUT;
    SET @arrival_public_id=NULL; SET @display_number=NULL;
    BEGIN TRY
      BEGIN TRANSACTION;
       DECLARE @lock_result int,@call_resource nvarchar(255)=CONCAT(N'arrival-call:',@branch_id,N':',@business_date,N':',@arrival_channel);
      EXEC @lock_result=sys.sp_getapplock @Resource=@call_resource,
          @LockMode='Exclusive',@LockOwner='Transaction',@LockTimeout=10000;
      IF @lock_result<0 THROW 53816,N'Không thể khóa hàng chờ quầy.',1;
       IF EXISTS (SELECT 1 FROM dbo.reception_arrivals ra WITH (UPDLOCK,HOLDLOCK)
           JOIN dbo.queue_sessions qs ON qs.queue_session_id=ra.queue_session_id
           WHERE qs.branch_id=@branch_id AND qs.queue_date_local=@business_date
             AND ra.arrival_channel=@arrival_channel AND ra.status='CALLED')
           THROW 53812,N'Quầy đang có số đã gọi; hãy hoàn tất hoặc chuyển lượt vắng xuống cuối.',1;
      SELECT TOP(1) @arrival_public_id=ra.public_id,@display_number=ra.display_number
      FROM dbo.reception_arrivals ra WITH (UPDLOCK,READPAST,ROWLOCK)
      JOIN dbo.queue_sessions qs ON qs.queue_session_id=ra.queue_session_id
      WHERE qs.branch_id=@branch_id AND qs.queue_date_local=@business_date
         AND qs.queue_type='GENERAL' AND qs.status='OPEN' AND ra.status='WAITING'
         AND ra.arrival_channel=@arrival_channel
       ORDER BY ra.call_order,ra.queue_number;
      IF @arrival_public_id IS NOT NULL
      BEGIN
           UPDATE dbo.reception_arrivals SET status='CALLED',called_at_utc=SYSUTCDATETIME(),call_count=call_count+1,
              called_by_user_id=@actor_user_id WHERE public_id=@arrival_public_id AND status='WAITING';
          DECLARE @called_entity varchar(100)=CONVERT(varchar(36),@arrival_public_id);
          EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'RECEPTION_ARRIVAL_CALLED',
              'RECEPTION_ARRIVAL',@called_entity;
      END;
      COMMIT TRANSACTION;
    END TRY BEGIN CATCH IF XACT_STATE()<>0 ROLLBACK TRANSACTION; THROW; END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_recall_arrival
    @actor_user_id bigint,@arrival_public_id uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @branch_id bigint,@business_date date;
    SELECT @branch_id=qs.branch_id FROM dbo.reception_arrivals ra
    JOIN dbo.queue_sessions qs ON qs.queue_session_id=ra.queue_session_id
    WHERE ra.public_id=@arrival_public_id;
    IF @branch_id IS NULL THROW 53810,N'Số tiếp đón không tồn tại.',1;
    EXEC dbo.sp_assert_permission @actor_user_id,'QUEUE_MANAGE',@branch_id;
    EXEC dbo.sp_get_branch_business_date @branch_id,NULL,@business_date OUTPUT;
    BEGIN TRY
      BEGIN TRANSACTION;
      UPDATE ra WITH (UPDLOCK) SET called_at_utc=SYSUTCDATETIME(),call_count=call_count+1,
          called_by_user_id=@actor_user_id
      FROM dbo.reception_arrivals ra JOIN dbo.queue_sessions qs ON qs.queue_session_id=ra.queue_session_id
      WHERE ra.public_id=@arrival_public_id AND ra.status='CALLED' AND qs.queue_date_local=@business_date;
      IF @@ROWCOUNT<>1 THROW 53812,N'Chỉ gọi lại số đang được gọi trong ngày.',1;
      EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'RECEPTION_ARRIVAL_RECALLED',
          'RECEPTION_ARRIVAL',@arrival_public_id;
      COMMIT TRANSACTION;
    END TRY BEGIN CATCH IF XACT_STATE()<>0 ROLLBACK TRANSACTION; THROW; END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_defer_arrival
    @actor_user_id bigint,@arrival_public_id uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @branch_id bigint,@session_id bigint,@channel varchar(10),@business_date date;
    SELECT @branch_id=qs.branch_id,@session_id=qs.queue_session_id,@channel=ra.arrival_channel
    FROM dbo.reception_arrivals ra JOIN dbo.queue_sessions qs ON qs.queue_session_id=ra.queue_session_id
    WHERE ra.public_id=@arrival_public_id;
    IF @branch_id IS NULL THROW 53810,N'Số tiếp đón không tồn tại.',1;
    EXEC dbo.sp_assert_permission @actor_user_id,'QUEUE_MANAGE',@branch_id;
    EXEC dbo.sp_get_branch_business_date @branch_id,NULL,@business_date OUTPUT;
    BEGIN TRY
      BEGIN TRANSACTION;
      DECLARE @lock_result int,@resource nvarchar(255)=CONCAT(N'arrival-call:',@branch_id,N':',@business_date,N':',@channel);
      EXEC @lock_result=sys.sp_getapplock @Resource=@resource,@LockMode='Exclusive',
          @LockOwner='Transaction',@LockTimeout=10000;
      IF @lock_result<0 THROW 53816,N'Không thể khóa hàng chờ quầy.',1;
      IF NOT EXISTS (SELECT 1 FROM dbo.reception_arrivals ra WITH (UPDLOCK,HOLDLOCK)
          JOIN dbo.queue_sessions qs ON qs.queue_session_id=ra.queue_session_id
          WHERE ra.public_id=@arrival_public_id AND ra.status='CALLED' AND qs.queue_date_local=@business_date)
          THROW 53812,N'Chỉ chuyển số đang gọi xuống cuối hàng.',1;
      DECLARE @next_order bigint;
      SELECT @next_order=COALESCE(MAX(call_order),0)+1 FROM dbo.reception_arrivals WITH (UPDLOCK,HOLDLOCK)
      WHERE queue_session_id=@session_id AND arrival_channel=@channel;
      UPDATE dbo.reception_arrivals SET status='WAITING',call_order=@next_order
      WHERE public_id=@arrival_public_id AND status='CALLED';
      EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'RECEPTION_ARRIVAL_DEFERRED',
          'RECEPTION_ARRIVAL',@arrival_public_id;
      COMMIT TRANSACTION;
    END TRY BEGIN CATCH IF XACT_STATE()<>0 ROLLBACK TRANSACTION; THROW; END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_cancel_arrival
    @actor_user_id bigint,@arrival_public_id uniqueidentifier,@reason nvarchar(500)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF LEN(LTRIM(RTRIM(COALESCE(@reason,N''))))<10 THROW 53810,N'Lý do hủy phải có ít nhất 10 ký tự.',1;
    DECLARE @branch_id bigint=(SELECT qs.branch_id FROM dbo.reception_arrivals ra
        JOIN dbo.queue_sessions qs ON qs.queue_session_id=ra.queue_session_id WHERE ra.public_id=@arrival_public_id);
    IF @branch_id IS NULL THROW 53810,N'Số tiếp đón không tồn tại.',1;
    EXEC dbo.sp_assert_permission @actor_user_id,'QUEUE_MANAGE',@branch_id;
    BEGIN TRANSACTION;
    UPDATE dbo.reception_arrivals WITH (UPDLOCK,HOLDLOCK) SET status='CANCELLED'
    WHERE public_id=@arrival_public_id AND status IN ('WAITING','CALLED');
    IF @@ROWCOUNT<>1 BEGIN ROLLBACK TRANSACTION; THROW 53812,N'Chỉ hủy được số chưa đăng ký khám.',1; END;
    DECLARE @cancel_entity varchar(100)=CONVERT(varchar(36),@arrival_public_id),
            @cancel_audit nvarchar(max)=CONCAT(N'{"reason":"',STRING_ESCAPE(@reason,'json'),N'"}');
    EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'RECEPTION_ARRIVAL_CANCELLED',
        'RECEPTION_ARRIVAL',@cancel_entity,NULL,@cancel_audit;
    COMMIT TRANSACTION;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_register_arrival
    @actor_user_id bigint,
    @arrival_public_id uniqueidentifier,
    @patient_public_id uniqueidentifier,
    @doctor_public_id uniqueidentifier=NULL,
    @room_public_id uniqueidentifier=NULL,
    @service_public_id uniqueidentifier=NULL,
    @chief_complaint nvarchar(1000)=NULL,
    @priority_level tinyint=0,
    @payment_method varchar(20)='CASH',
    @external_transaction_id nvarchar(150)=NULL,
    @idempotency_key uniqueidentifier,
    @encounter_public_id uniqueidentifier OUTPUT,
    @queue_ticket_public_id uniqueidentifier OUTPUT,
    @payment_public_id uniqueidentifier OUTPUT,
    @display_number varchar(20) OUTPUT,
    @payment_amount decimal(19,2) OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF @priority_level NOT BETWEEN 0 AND 9 OR @payment_method NOT IN ('CASH','CARD','BANK_TRANSFER','EWALLET','OTHER')
        THROW 53810,N'Mức ưu tiên hoặc phương thức thu tiền không hợp lệ.',1;
    IF @payment_method<>'CASH' AND NULLIF(LTRIM(RTRIM(@external_transaction_id)),N'') IS NULL
        THROW 53810,N'Thu không dùng tiền mặt cần mã giao dịch.',1;
    DECLARE @arrival_id bigint,@branch_id bigint,@appointment_id bigint,@arrival_patient_id bigint,
            @patient_id bigint=(SELECT patient_id FROM dbo.patients WHERE public_id=@patient_public_id),
            @doctor_id bigint=(SELECT doctor_id FROM dbo.doctors WHERE public_id=@doctor_public_id),
            @room_id bigint=(SELECT room_id FROM dbo.rooms WHERE public_id=@room_public_id),
            @service_id bigint=(SELECT service_id FROM dbo.services WHERE public_id=@service_public_id),
            @encounter_id bigint,@ticket_id bigint,@payment_id bigint,@status varchar(20),
            @identity_last4 varchar(4),@patient_last4 varchar(4),@old_key uniqueidentifier,@old_hash binary(32);
    SELECT @arrival_id=ra.arrival_id,@branch_id=qs.branch_id
    FROM dbo.reception_arrivals ra JOIN dbo.queue_sessions qs ON qs.queue_session_id=ra.queue_session_id
    WHERE ra.public_id=@arrival_public_id;
    IF @arrival_id IS NULL OR @patient_id IS NULL THROW 53810,N'Số tiếp đón hoặc hồ sơ bệnh nhân không tồn tại.',1;
    EXEC dbo.sp_assert_permission @actor_user_id,'ENCOUNTERS_CREATE',@branch_id;
    EXEC dbo.sp_assert_permission @actor_user_id,'QUEUE_MANAGE',@branch_id;
    DECLARE @request_hash binary(32)=HASHBYTES('SHA2_256',CONCAT(@arrival_public_id,'|',@patient_public_id,'|',
        COALESCE(CONVERT(varchar(36),@doctor_public_id),''),'|',COALESCE(CONVERT(varchar(36),@room_public_id),''),'|',
        COALESCE(CONVERT(varchar(36),@service_public_id),''),'|',COALESCE(@chief_complaint,N''),'|',@priority_level,'|',
        @payment_method,'|',COALESCE(@external_transaction_id,N'')));
    BEGIN TRY
      BEGIN TRANSACTION;
      SELECT @status=status,@appointment_id=appointment_id,@arrival_patient_id=patient_id,
             @identity_last4=identity_last4,@old_key=registration_key,@old_hash=registration_hash,
             @encounter_id=encounter_id,@display_number=display_number
      FROM dbo.reception_arrivals WITH (UPDLOCK,HOLDLOCK) WHERE arrival_id=@arrival_id;
      IF @status='REGISTERED'
      BEGIN
          IF @old_key<>@idempotency_key OR @old_hash<>@request_hash
              THROW 53814,N'Số này đã đăng ký với dữ liệu khác.',1;
          SELECT @encounter_public_id=public_id FROM dbo.encounters WHERE encounter_id=@encounter_id;
          SELECT @queue_ticket_public_id=public_id FROM dbo.queue_tickets WHERE encounter_id=@encounter_id;
          SELECT @payment_id=payment_id FROM dbo.registration_prepayments WHERE arrival_id=@arrival_id;
          SELECT @payment_public_id=public_id,@payment_amount=amount FROM dbo.payments WHERE payment_id=@payment_id;
          IF @payment_id IS NULL SET @payment_amount=0;
          COMMIT TRANSACTION; RETURN;
      END;
      IF @status<>'CALLED' THROW 53812,N'Chỉ đăng ký số đã được gọi đến quầy.',1;
      SELECT @patient_last4=RIGHT(national_id_normalized,4)
      FROM dbo.patients WITH (UPDLOCK,HOLDLOCK)
      WHERE patient_id=@patient_id AND status='ACTIVE';
      IF @@ROWCOUNT=0 THROW 53810,N'Hồ sơ bệnh nhân không còn hoạt động.',1;
      IF @identity_last4 IS NOT NULL AND @patient_last4 IS NOT NULL AND @identity_last4<>@patient_last4
          THROW 53813,N'Giấy tờ không khớp hồ sơ bệnh nhân.',1;
      IF @appointment_id IS NOT NULL
      BEGIN
          IF @arrival_patient_id<>@patient_id THROW 53813,N'Bệnh nhân không khớp lịch online.',1;
          EXEC dbo.sp_check_in_appointment @actor_user_id=@actor_user_id,@appointment_id=@appointment_id,
              @priority_level=@priority_level,@idempotency_key=@idempotency_key,
              @encounter_id=@encounter_id OUTPUT,@queue_ticket_id=@ticket_id OUTPUT,
              @display_number=@display_number OUTPUT,@arrival_id=@arrival_id;
      END
      ELSE
      BEGIN
          IF @doctor_id IS NULL OR @room_id IS NULL OR @service_id IS NULL
              THROW 53810,N'Khách trực tiếp cần dịch vụ, bác sĩ và phòng.',1;
          EXEC dbo.sp_create_walk_in_encounter @actor_user_id=@actor_user_id,@branch_id=@branch_id,
              @patient_id=@patient_id,@doctor_id=@doctor_id,@room_id=@room_id,@service_id=@service_id,
              @chief_complaint=@chief_complaint,@priority_level=@priority_level,
              @idempotency_key=@idempotency_key,@encounter_id=@encounter_id OUTPUT,
              @queue_ticket_id=@ticket_id OUTPUT,@display_number=@display_number OUTPUT,@arrival_id=@arrival_id;
      END;
      SELECT TOP(1) @payment_amount=es.line_amount FROM dbo.encounter_services es
      WHERE es.encounter_id=@encounter_id ORDER BY es.encounter_service_id;
      IF @payment_amount IS NULL THROW 53818,N'Không tìm thấy phí khám ban đầu.',1;
      IF @payment_amount>0
      BEGIN
          DECLARE @business_date date,@payment_number varchar(40);
          EXEC dbo.sp_get_branch_business_date @branch_id,NULL,@business_date OUTPUT;
          EXEC dbo.sp_next_document_number @branch_id,'PAYMENT',@business_date,'TT',@payment_number OUTPUT;
          INSERT dbo.payments(payment_number,branch_id,patient_id,amount,payment_method,status,
              external_transaction_id,idempotency_key,received_by_user_id,notes)
          VALUES(@payment_number,@branch_id,@patient_id,@payment_amount,@payment_method,'SUCCEEDED',
              @external_transaction_id,@idempotency_key,@actor_user_id,N'Thu phí khám tại quầy tiếp đón');
          SET @payment_id=SCOPE_IDENTITY();
          INSERT dbo.registration_prepayments(arrival_id,encounter_id,payment_id)
          VALUES(@arrival_id,@encounter_id,@payment_id);
          SELECT @payment_public_id=public_id FROM dbo.payments WHERE payment_id=@payment_id;
          INSERT dbo.outbox_events(aggregate_type,aggregate_id,event_type,payload_json)
          VALUES('PAYMENT',CONVERT(varchar(36),@payment_public_id),'REGISTRATION_PAYMENT_RECORDED',
              CONCAT(N'{"paymentPublicId":"',CONVERT(varchar(36),@payment_public_id),
                  N'","encounterPublicId":"',(SELECT CONVERT(varchar(36),public_id)
                      FROM dbo.encounters WHERE encounter_id=@encounter_id),N'"}'));
          DECLARE @payment_entity varchar(100)=CONVERT(varchar(36),@payment_public_id);
          EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'REGISTRATION_PAYMENT_RECORDED',
              'PAYMENT',@payment_entity;
      END;
      UPDATE dbo.reception_arrivals SET patient_id=@patient_id,encounter_id=@encounter_id,
          status='REGISTERED',registered_at_utc=SYSUTCDATETIME(),registration_key=@idempotency_key,
          registration_hash=@request_hash WHERE arrival_id=@arrival_id;
      SELECT @encounter_public_id=public_id FROM dbo.encounters WHERE encounter_id=@encounter_id;
      SELECT @queue_ticket_public_id=public_id FROM dbo.queue_tickets WHERE queue_ticket_id=@ticket_id;
      DECLARE @registered_entity varchar(100)=CONVERT(varchar(36),@arrival_public_id);
      EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'RECEPTION_ARRIVAL_REGISTERED',
          'RECEPTION_ARRIVAL',@registered_entity;
      COMMIT TRANSACTION;
    END TRY BEGIN CATCH IF XACT_STATE()<>0 ROLLBACK TRANSACTION; THROW; END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_refund_registration
    @actor_user_id bigint,@arrival_public_id uniqueidentifier,
    @amount decimal(19,2),@refund_method varchar(20),
    @external_transaction_id nvarchar(150)=NULL,@reason nvarchar(500),
    @idempotency_key uniqueidentifier,@refund_public_id uniqueidentifier OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF @amount<=0 OR LEN(LTRIM(RTRIM(COALESCE(@reason,N''))))<10
        OR @refund_method NOT IN ('CASH','CARD','BANK_TRANSFER','EWALLET','OTHER')
        OR (@refund_method<>'CASH' AND NULLIF(LTRIM(RTRIM(@external_transaction_id)),N'') IS NULL)
        THROW 53810,N'Thông tin hoàn tiền không hợp lệ.',1;
    DECLARE @prepayment_id bigint,@payment_id bigint,@branch_id bigint,@paid decimal(19,2),
            @applied_invoice_id bigint;
    SELECT @prepayment_id=rp.registration_prepayment_id,@payment_id=rp.payment_id,
        @branch_id=p.branch_id,@paid=p.amount,@applied_invoice_id=rp.applied_invoice_id
    FROM dbo.registration_prepayments rp JOIN dbo.reception_arrivals ra ON ra.arrival_id=rp.arrival_id
    JOIN dbo.payments p ON p.payment_id=rp.payment_id WHERE ra.public_id=@arrival_public_id;
    IF @prepayment_id IS NULL THROW 53810,N'Không có tiền khám đã thu cho số này.',1;
    EXEC dbo.sp_assert_permission @actor_user_id,'PAYMENT_REFUND',@branch_id;
    BEGIN TRY
      BEGIN TRANSACTION;
      IF EXISTS (SELECT 1 FROM dbo.payment_refunds WITH (UPDLOCK,HOLDLOCK)
          WHERE idempotency_key=@idempotency_key AND
            (payment_id<>@payment_id OR amount<>@amount OR refund_method<>@refund_method
             OR COALESCE(external_transaction_id,N'')<>COALESCE(@external_transaction_id,N'')
             OR reason<>@reason))
          THROW 53814,N'Khóa hoàn tiền đã dùng với dữ liệu khác.',1;
      SELECT @refund_public_id=public_id FROM dbo.payment_refunds WITH (UPDLOCK,HOLDLOCK)
      WHERE idempotency_key=@idempotency_key;
      IF @refund_public_id IS NOT NULL BEGIN COMMIT TRANSACTION; RETURN; END;
      SELECT @applied_invoice_id=applied_invoice_id FROM dbo.registration_prepayments WITH (UPDLOCK,HOLDLOCK)
      WHERE registration_prepayment_id=@prepayment_id;
      IF @applied_invoice_id IS NOT NULL THROW 53819,N'Tiền đã vào hóa đơn; hoàn tại quầy thu ngân.',1;
      DECLARE @refunded decimal(19,2);
      SELECT @refunded=COALESCE(SUM(pr.amount),0) FROM dbo.registration_refunds rr
      JOIN dbo.payment_refunds pr ON pr.payment_refund_id=rr.payment_refund_id AND pr.status='SUCCEEDED'
      WHERE rr.registration_prepayment_id=@prepayment_id;
      IF @amount>@paid-@refunded THROW 53820,N'Số tiền hoàn vượt khoản đã thu.',1;
      DECLARE @business_date date,@refund_number varchar(40),@refund_id bigint;
      EXEC dbo.sp_get_branch_business_date @branch_id,NULL,@business_date OUTPUT;
      EXEC dbo.sp_next_document_number @branch_id,'REFUND',@business_date,'HT',@refund_number OUTPUT;
      INSERT dbo.payment_refunds(refund_number,payment_id,amount,refund_method,status,
          external_transaction_id,idempotency_key,reason,refunded_by_user_id)
      VALUES(@refund_number,@payment_id,@amount,@refund_method,'SUCCEEDED',
          @external_transaction_id,@idempotency_key,@reason,@actor_user_id);
      SET @refund_id=SCOPE_IDENTITY();
      INSERT dbo.registration_refunds(registration_prepayment_id,payment_refund_id)
      VALUES(@prepayment_id,@refund_id);
      SELECT @refund_public_id=public_id FROM dbo.payment_refunds WHERE payment_refund_id=@refund_id;
      DECLARE @refund_entity varchar(100)=CONVERT(varchar(36),@refund_public_id),
              @audit_json nvarchar(max)=CONCAT(N'{"amount":"',CONVERT(varchar(30),@amount),
                  N'","reason":"',STRING_ESCAPE(@reason,'json'),N'"}');
      EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'REGISTRATION_PAYMENT_REFUNDED',
          'PAYMENT_REFUND',@refund_entity,NULL,@audit_json;
      COMMIT TRANSACTION;
    END TRY BEGIN CATCH IF XACT_STATE()<>0 ROLLBACK TRANSACTION; THROW; END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_list_service_prepayments
    @actor_user_id bigint,@branch_public_id uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @branch_id bigint=(SELECT branch_id FROM dbo.branches WHERE public_id=@branch_public_id AND is_active=1);
    IF @branch_id IS NULL THROW 53810,N'Chi nhánh không tồn tại.',1;
    EXEC dbo.sp_assert_permission @actor_user_id,'QUEUE_MANAGE',@branch_id;
    SELECT TOP (200) CONVERT(varchar(36),es.public_id) AS publicId,
           CONVERT(varchar(36),e.public_id) AS encounterPublicId,e.encounter_code AS encounterCode,
           p.full_name AS patientName,p.patient_code AS patientCode,
           es.service_name_snapshot AS serviceName,es.service_code_snapshot AS serviceCode,
           CONVERT(varchar(30),es.line_amount) AS amount,es.status,
           q.display_number AS displayNumber,d_emp.full_name AS doctorName,
           pay.payment_number AS paymentNumber,pay.paid_at_utc AS paidAtUtc
    FROM dbo.encounter_services es
    JOIN dbo.encounters e ON e.encounter_id=es.encounter_id
    JOIN dbo.patients p ON p.patient_id=e.patient_id
    JOIN dbo.doctors d ON d.doctor_id=e.attending_doctor_id
    JOIN dbo.employees d_emp ON d_emp.employee_id=d.employee_id
    LEFT JOIN dbo.queue_tickets q ON q.encounter_id=e.encounter_id
    LEFT JOIN dbo.encounter_service_prepayments esp ON esp.encounter_service_id=es.encounter_service_id
    LEFT JOIN dbo.payments pay ON pay.payment_id=esp.payment_id AND pay.status='SUCCEEDED'
    WHERE e.branch_id=@branch_id AND e.status IN ('IN_PROGRESS','COMPLETED','SIGNED') AND es.requires_prepayment=1
      AND es.status IN ('ORDERED','IN_PROGRESS','COMPLETED')
    ORDER BY CASE WHEN pay.payment_id IS NULL THEN 0 ELSE 1 END,es.ordered_at_utc DESC;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_clinic_record_service_prepayment
    @actor_user_id bigint,@encounter_service_public_id uniqueidentifier,
    @payment_method varchar(20),@external_transaction_id nvarchar(150)=NULL,
    @idempotency_key uniqueidentifier,@payment_public_id uniqueidentifier OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF @payment_method NOT IN ('CASH','CARD','BANK_TRANSFER','EWALLET','OTHER')
      OR (@payment_method<>'CASH' AND NULLIF(TRIM(@external_transaction_id),N'') IS NULL)
        THROW 53810,N'Phương thức thanh toán không hợp lệ.',1;
    DECLARE @branch_id bigint,@patient_id bigint,@service_id bigint,@encounter_status varchar(20),
            @service_status varchar(20),@amount decimal(19,2),@requires_prepayment bit;
    SELECT @service_id=es.encounter_service_id,@branch_id=e.branch_id,@patient_id=e.patient_id,
           @encounter_status=e.status,@service_status=es.status,@amount=es.line_amount,
           @requires_prepayment=es.requires_prepayment
    FROM dbo.encounter_services es JOIN dbo.encounters e ON e.encounter_id=es.encounter_id
    WHERE es.public_id=@encounter_service_public_id;
    IF @service_id IS NULL THROW 53803,N'Chỉ định không tồn tại.',1;
    EXEC dbo.sp_assert_permission @actor_user_id,'QUEUE_MANAGE',@branch_id;
    BEGIN TRY
      BEGIN TRANSACTION;
      SELECT @service_status=es.status,@amount=es.line_amount,@requires_prepayment=es.requires_prepayment,
             @encounter_status=e.status
      FROM dbo.encounter_services es WITH (UPDLOCK,HOLDLOCK)
      JOIN dbo.encounters e WITH (UPDLOCK,HOLDLOCK) ON e.encounter_id=es.encounter_id
      WHERE es.encounter_service_id=@service_id;
      SELECT @payment_public_id=p.public_id
      FROM dbo.encounter_service_prepayments esp WITH (UPDLOCK,HOLDLOCK)
      JOIN dbo.payments p ON p.payment_id=esp.payment_id
      WHERE esp.encounter_service_id=@service_id AND p.idempotency_key=@idempotency_key
        AND p.payment_method=@payment_method
        AND COALESCE(p.external_transaction_id,N'')=COALESCE(@external_transaction_id,N'');
      IF @payment_public_id IS NOT NULL BEGIN COMMIT TRANSACTION; RETURN; END;
      IF EXISTS (SELECT 1 FROM dbo.encounter_service_prepayments WHERE encounter_service_id=@service_id)
          THROW 53822,N'Chỉ định này đã được thu tiền.',1;
      IF @encounter_status<>'IN_PROGRESS' OR @service_status NOT IN ('ORDERED','IN_PROGRESS')
        OR @requires_prepayment<>1 OR @amount<=0
          THROW 53823,N'Chỉ định không còn ở trạng thái chờ thu.',1;
      DECLARE @business_date date,@payment_number varchar(40);
      EXEC dbo.sp_get_branch_business_date @branch_id,NULL,@business_date OUTPUT;
      EXEC dbo.sp_next_document_number @branch_id,'PAYMENT',@business_date,'TT',@payment_number OUTPUT;
      INSERT dbo.payments(payment_number,branch_id,patient_id,amount,payment_method,status,
          external_transaction_id,idempotency_key,received_by_user_id,notes)
      VALUES(@payment_number,@branch_id,@patient_id,@amount,@payment_method,'SUCCEEDED',
          @external_transaction_id,@idempotency_key,@actor_user_id,N'Thu tiền dịch vụ chỉ định trong lượt khám');
      DECLARE @payment_id bigint=SCOPE_IDENTITY();
      INSERT dbo.encounter_service_prepayments(encounter_service_id,payment_id) VALUES(@service_id,@payment_id);
      SELECT @payment_public_id=public_id FROM dbo.payments WHERE payment_id=@payment_id;
      EXEC dbo.sp_write_audit @actor_user_id,@branch_id,'SERVICE_PREPAYMENT_RECORDED',
          'PAYMENT',@payment_public_id;
      COMMIT TRANSACTION;
    END TRY BEGIN CATCH IF XACT_STATE()<>0 ROLLBACK TRANSACTION; THROW; END CATCH;
END;
GO

/*=============================================================================
  19. DATABASE ROLES VÀ QUYỀN TỐI THIỂU

  Ví dụ sau khi DBA tạo login/user cho backend:
    ALTER ROLE clinic_api_executor ADD MEMBER [clinic_api_user];
  Worker hết hạn hold:
    ALTER ROLE clinic_job_executor ADD MEMBER [clinic_job_user];
  Tài khoản báo cáo:
    ALTER ROLE clinic_report_reader ADD MEMBER [clinic_report_user];
=============================================================================*/

IF DATABASE_PRINCIPAL_ID(N'clinic_api_executor') IS NULL
    CREATE ROLE clinic_api_executor AUTHORIZATION dbo;
IF DATABASE_PRINCIPAL_ID(N'clinic_job_executor') IS NULL
    CREATE ROLE clinic_job_executor AUTHORIZATION dbo;
IF DATABASE_PRINCIPAL_ID(N'clinic_report_reader') IS NULL
    CREATE ROLE clinic_report_reader AUTHORIZATION dbo;
IF DATABASE_PRINCIPAL_ID(N'auth_core_executor') IS NULL
    CREATE ROLE auth_core_executor AUTHORIZATION dbo;
GO

DENY INSERT, UPDATE, DELETE ON SCHEMA::dbo TO clinic_api_executor;
DENY INSERT, UPDATE, DELETE ON SCHEMA::dbo TO clinic_job_executor;
DENY SELECT, INSERT, UPDATE, DELETE ON SCHEMA::dbo TO clinic_report_reader;
DENY INSERT, UPDATE, DELETE ON SCHEMA::dbo TO auth_core_executor;
GO

GRANT EXECUTE ON OBJECT::dbo.sp_auth_record_login_failure TO auth_core_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_auth_create_session TO auth_core_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_auth_rotate_session TO auth_core_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_auth_revoke_session TO auth_core_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_auth_revoke_all_sessions TO auth_core_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_auth_create_password_reset TO auth_core_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_auth_cancel_password_reset TO auth_core_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_auth_consume_password_reset TO auth_core_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_auth_change_password TO auth_core_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_auth_create_patient_registration TO auth_core_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_auth_cancel_patient_registration TO auth_core_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_auth_verify_patient_registration TO auth_core_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_auth_request_patient_link TO auth_core_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_auth_get_patient_access TO auth_core_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_auth_cancel_patient_link_request TO auth_core_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_auth_decide_patient_link_request TO auth_core_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_auth_revoke_patient_link TO auth_core_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_auth_list_patient_link_requests TO auth_core_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_create_staff_account TO auth_core_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_update_staff_account TO auth_core_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_set_staff_account_status TO auth_core_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_unlock_staff_account TO auth_core_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_grant_user_role TO auth_core_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_revoke_user_role TO auth_core_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_create_patient_portal_account TO auth_core_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_link_user_patient TO auth_core_executor;
GRANT SELECT ON OBJECT::dbo.v_auth_patient_reference_v1 TO auth_core_executor;
GRANT SELECT ON OBJECT::dbo.users TO auth_core_executor;
GRANT SELECT ON OBJECT::dbo.user_roles TO auth_core_executor;
GRANT SELECT ON OBJECT::dbo.roles TO auth_core_executor;
GRANT SELECT ON OBJECT::dbo.role_permissions TO auth_core_executor;
GRANT SELECT ON OBJECT::dbo.permissions TO auth_core_executor;
GRANT SELECT ON OBJECT::dbo.branches TO auth_core_executor;
GRANT SELECT ON OBJECT::dbo.employees TO auth_core_executor;
GRANT SELECT ON OBJECT::dbo.doctors TO auth_core_executor;
GRANT SELECT ON OBJECT::dbo.specialties TO auth_core_executor;
GRANT SELECT ON OBJECT::dbo.doctor_specialties TO auth_core_executor;
GRANT SELECT ON OBJECT::dbo.password_reset_challenges TO auth_core_executor;
GO

REVOKE EXECUTE ON OBJECT::dbo.sp_create_staff_account FROM clinic_api_executor;
REVOKE EXECUTE ON OBJECT::dbo.sp_auth_create_password_reset FROM clinic_api_executor;
REVOKE EXECUTE ON OBJECT::dbo.sp_auth_cancel_password_reset FROM clinic_api_executor;
REVOKE EXECUTE ON OBJECT::dbo.sp_auth_consume_password_reset FROM clinic_api_executor;
REVOKE EXECUTE ON OBJECT::dbo.sp_auth_change_password FROM clinic_api_executor;
REVOKE EXECUTE ON OBJECT::dbo.sp_auth_create_patient_registration FROM clinic_api_executor;
REVOKE EXECUTE ON OBJECT::dbo.sp_auth_cancel_patient_registration FROM clinic_api_executor;
REVOKE EXECUTE ON OBJECT::dbo.sp_auth_verify_patient_registration FROM clinic_api_executor;
REVOKE EXECUTE ON OBJECT::dbo.sp_auth_request_patient_link FROM clinic_api_executor;
REVOKE EXECUTE ON OBJECT::dbo.sp_auth_get_patient_access FROM clinic_api_executor;
REVOKE EXECUTE ON OBJECT::dbo.sp_auth_cancel_patient_link_request FROM clinic_api_executor;
REVOKE EXECUTE ON OBJECT::dbo.sp_auth_decide_patient_link_request FROM clinic_api_executor;
REVOKE EXECUTE ON OBJECT::dbo.sp_auth_revoke_patient_link FROM clinic_api_executor;
REVOKE EXECUTE ON OBJECT::dbo.sp_auth_list_patient_link_requests FROM clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_create_room TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_catalog_create_branch TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_catalog_update_branch TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_catalog_create_specialty TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_catalog_update_specialty TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_catalog_create_category TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_catalog_update_category TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_update_room TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_create_service TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_update_service TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_set_branch_service_price TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_assign_doctor_service TO clinic_api_executor;
REVOKE EXECUTE ON OBJECT::dbo.sp_create_medicine_batch FROM clinic_api_executor;
REVOKE EXECUTE ON OBJECT::dbo.sp_grant_user_role FROM clinic_api_executor;
REVOKE EXECUTE ON OBJECT::dbo.sp_revoke_user_role FROM clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_create_patient TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_update_patient TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_replace_emergency_contacts TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_preview_patient_merge TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_merge_patients TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_list_patient_merge_history TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_get_my_emergency_contacts TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_replace_my_emergency_contacts TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_patient_branches TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_search_patients TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_find_patient_duplicates TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_get_patient TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_get_patient_clinical_summary TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_add_patient_allergy TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_deactivate_patient_allergy TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_add_patient_condition TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_resolve_patient_condition TO clinic_api_executor;
REVOKE EXECUTE ON OBJECT::dbo.sp_create_patient_portal_account FROM clinic_api_executor;
REVOKE EXECUTE ON OBJECT::dbo.sp_link_user_patient FROM clinic_api_executor;
REVOKE EXECUTE ON OBJECT::dbo.sp_create_doctor_working_schedule FROM clinic_api_executor;
REVOKE EXECUTE ON OBJECT::dbo.sp_generate_doctor_slots FROM clinic_api_executor;
REVOKE EXECUTE ON OBJECT::dbo.sp_book_appointment FROM clinic_api_executor;
REVOKE EXECUTE ON OBJECT::dbo.sp_confirm_appointment FROM clinic_api_executor;
REVOKE EXECUTE ON OBJECT::dbo.sp_cancel_appointment FROM clinic_api_executor;
REVOKE EXECUTE ON OBJECT::dbo.sp_reschedule_appointment FROM clinic_api_executor;
REVOKE EXECUTE ON OBJECT::dbo.sp_mark_appointment_no_show FROM clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_get_scheduling TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_list_schedule_slots_by_date TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_create_working_schedule TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_update_working_schedule TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_delete_working_schedule TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_list_my_working_schedules TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_decide_working_schedule TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_publish_working_schedule TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_generate_slots TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_request_time_off TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_list_time_off TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_decide_time_off TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_book_appointment TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_reschedule_appointment TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_confirm_appointment TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_cancel_appointment TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_mark_appointment_no_show TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_list_my_appointments TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_list_admin_appointments TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_list_admin_available_slots TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_get_appointment TO clinic_api_executor;
REVOKE EXECUTE ON OBJECT::dbo.sp_check_in_appointment FROM clinic_api_executor;
REVOKE EXECUTE ON OBJECT::dbo.sp_create_walk_in_encounter FROM clinic_api_executor;
REVOKE EXECUTE ON OBJECT::dbo.sp_call_next_queue_ticket FROM clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_reception_branches TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_get_reception TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_list_service_prepayments TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_record_service_prepayment TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_issue_arrival TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_get_arrivals TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_call_next_arrival TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_cancel_arrival TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_register_arrival TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_refund_registration TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_public_queue_board TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_audit_branches TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_list_audit_events TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_delivery_workspace TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_retry_outbox_event TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_retry_notification TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_resolve_notification TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_search_reception_patients TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_check_in_appointment TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_create_walk_in_encounter TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_call_next_queue_ticket TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_change_queue_ticket_status TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_change_queue_session_status TO clinic_api_executor;
REVOKE EXECUTE ON OBJECT::dbo.sp_start_encounter FROM clinic_api_executor;
REVOKE EXECUTE ON OBJECT::dbo.sp_update_encounter_clinical_notes FROM clinic_api_executor;
REVOKE EXECUTE ON OBJECT::dbo.sp_add_vital_signs FROM clinic_api_executor;
REVOKE EXECUTE ON OBJECT::dbo.sp_add_encounter_diagnosis FROM clinic_api_executor;
REVOKE EXECUTE ON OBJECT::dbo.sp_order_encounter_service FROM clinic_api_executor;
REVOKE EXECUTE ON OBJECT::dbo.sp_finalize_service_result FROM clinic_api_executor;
REVOKE EXECUTE ON OBJECT::dbo.sp_assert_service_result_schema FROM clinic_api_executor;
REVOKE EXECUTE ON OBJECT::dbo.sp_complete_encounter FROM clinic_api_executor;
REVOKE EXECUTE ON OBJECT::dbo.sp_sign_encounter FROM clinic_api_executor;
REVOKE EXECUTE ON OBJECT::dbo.sp_compute_encounter_signature_hash FROM clinic_api_executor;
REVOKE EXECUTE ON OBJECT::dbo.sp_add_encounter_amendment FROM clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_clinical_branches TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_list_encounters TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_get_encounter TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_doctor_queue_action TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_preview_doctor_next_queue_ticket TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_start_encounter TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_update_encounter_clinical_notes TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_add_vital_signs TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_add_encounter_diagnosis TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_order_encounter_service TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_finalize_service_result TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_complete_encounter TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_sign_encounter TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_add_encounter_amendment TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_cancel_encounter TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_release_encounter_to_patient TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_list_patient_clinical_records TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_get_patient_clinical_record TO clinic_api_executor;
REVOKE EXECUTE ON OBJECT::dbo.sp_cancel_encounter FROM clinic_api_executor;
REVOKE EXECUTE ON OBJECT::dbo.sp_create_prescription FROM clinic_api_executor;
REVOKE EXECUTE ON OBJECT::dbo.sp_add_prescription_item FROM clinic_api_executor;
REVOKE EXECUTE ON OBJECT::dbo.sp_issue_prescription FROM clinic_api_executor;
REVOKE EXECUTE ON OBJECT::dbo.sp_cancel_prescription FROM clinic_api_executor;
REVOKE EXECUTE ON OBJECT::dbo.sp_receive_stock FROM clinic_api_executor;
REVOKE EXECUTE ON OBJECT::dbo.sp_open_dispensation FROM clinic_api_executor;
REVOKE EXECUTE ON OBJECT::dbo.sp_expire_prescription_if_due FROM clinic_api_executor;
REVOKE EXECUTE ON OBJECT::dbo.sp_expire_due_prescriptions_system FROM clinic_api_executor;
REVOKE EXECUTE ON OBJECT::dbo.sp_dispense_prescription_item FROM clinic_api_executor;
REVOKE EXECUTE ON OBJECT::dbo.sp_complete_dispensation FROM clinic_api_executor;
REVOKE EXECUTE ON OBJECT::dbo.sp_reverse_dispensation_item FROM clinic_api_executor;
REVOKE EXECUTE ON OBJECT::dbo.sp_cancel_dispensation FROM clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_pharmacy_branches TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_pharmacy_workspace TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_get_prescription TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_create_medicine TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_create_batch TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_create_inventory_location TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_create_prescription TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_add_prescription_item TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_issue_prescription TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_cancel_prescription TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_receive_stock TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_open_dispensation TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_dispense_item TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_complete_dispensation TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_reverse_dispensation_item TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_cancel_dispensation TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_reconcile_stock TO clinic_api_executor;
REVOKE EXECUTE ON OBJECT::dbo.sp_create_invoice FROM clinic_api_executor;
REVOKE EXECUTE ON OBJECT::dbo.sp_sync_invoice_items FROM clinic_api_executor;
REVOKE EXECUTE ON OBJECT::dbo.sp_add_manual_invoice_item FROM clinic_api_executor;
REVOKE EXECUTE ON OBJECT::dbo.sp_set_invoice_insurance_amount FROM clinic_api_executor;
REVOKE EXECUTE ON OBJECT::dbo.sp_issue_invoice FROM clinic_api_executor;
REVOKE EXECUTE ON OBJECT::dbo.sp_record_invoice_payment FROM clinic_api_executor;
REVOKE EXECUTE ON OBJECT::dbo.sp_refund_payment_allocation FROM clinic_api_executor;
REVOKE EXECUTE ON OBJECT::dbo.sp_void_invoice FROM clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_billing_branches TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_billing_workspace TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_get_invoice TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_create_invoice TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_sync_invoice TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_add_manual_invoice_item TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_set_invoice_insurance TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_issue_invoice TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_record_invoice_payment TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_refund_payment TO clinic_api_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_void_invoice TO clinic_api_executor;
GO

GRANT EXECUTE ON OBJECT::dbo.sp_expire_appointment_holds TO clinic_job_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_expire_due_prescriptions_system TO clinic_job_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_generate_doctor_slots_system TO clinic_job_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_generate_all_doctor_slots_system TO clinic_job_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_schedule_appointment_reminders TO clinic_job_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_claim_outbox_events TO clinic_job_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_complete_outbox_event TO clinic_job_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_fail_outbox_event TO clinic_job_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_materialize_appointment_notification TO clinic_job_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_claim_notifications TO clinic_job_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_complete_notification TO clinic_job_executor;
GRANT EXECUTE ON OBJECT::dbo.sp_fail_notification TO clinic_job_executor;
GO

GRANT SELECT ON OBJECT::dbo.v_available_appointment_slots TO clinic_api_executor;
GRANT SELECT ON OBJECT::dbo.v_doctor_daily_schedule TO clinic_api_executor;
GRANT SELECT ON OBJECT::dbo.v_current_queue TO clinic_api_executor;
GRANT SELECT ON OBJECT::dbo.v_patient_encounter_history TO clinic_api_executor;
GRANT SELECT ON OBJECT::dbo.v_prescription_remaining TO clinic_api_executor;
GRANT SELECT ON OBJECT::dbo.v_inventory_by_batch TO clinic_api_executor;
GRANT SELECT ON OBJECT::dbo.v_low_stock TO clinic_api_executor;
GRANT SELECT ON OBJECT::dbo.v_expiring_medicine_batches TO clinic_api_executor;
GRANT SELECT ON OBJECT::dbo.v_invoice_balances TO clinic_api_executor;
GRANT SELECT ON OBJECT::dbo.v_clinic_principal_v1 TO clinic_api_executor;
GRANT SELECT ON OBJECT::dbo.v_public_branches_v1 TO clinic_api_executor;
GRANT SELECT ON OBJECT::dbo.v_public_specialties_v1 TO clinic_api_executor;
GRANT SELECT ON OBJECT::dbo.v_public_services_v1 TO clinic_api_executor;
GRANT SELECT ON OBJECT::dbo.v_public_doctors_v1 TO clinic_api_executor;
GRANT SELECT ON OBJECT::dbo.v_catalog_rooms_v1 TO clinic_api_executor;
GRANT SELECT ON OBJECT::dbo.v_catalog_branches_v1 TO clinic_api_executor;
GRANT SELECT ON OBJECT::dbo.v_catalog_categories_v1 TO clinic_api_executor;
GRANT SELECT ON OBJECT::dbo.v_catalog_specialties_v1 TO clinic_api_executor;
GRANT SELECT ON OBJECT::dbo.v_catalog_services_v1 TO clinic_api_executor;
GO

-- Reporting is procedure-only: remove legacy view grants so actor, capability and
-- branch checks inside the public read procedures cannot be bypassed.
REVOKE SELECT ON OBJECT::dbo.v_doctor_daily_schedule FROM clinic_report_reader;
REVOKE SELECT ON OBJECT::dbo.v_current_queue FROM clinic_report_reader;
REVOKE SELECT ON OBJECT::dbo.v_patient_encounter_history FROM clinic_report_reader;
REVOKE SELECT ON OBJECT::dbo.v_inventory_by_batch FROM clinic_report_reader;
REVOKE SELECT ON OBJECT::dbo.v_low_stock FROM clinic_report_reader;
REVOKE SELECT ON OBJECT::dbo.v_expiring_medicine_batches FROM clinic_report_reader;
REVOKE SELECT ON OBJECT::dbo.v_inventory_reconciliation FROM clinic_report_reader;
REVOKE SELECT ON OBJECT::dbo.v_invoice_balances FROM clinic_report_reader;
REVOKE SELECT ON OBJECT::dbo.v_daily_cash_collection FROM clinic_report_reader;
REVOKE SELECT ON OBJECT::dbo.v_doctor_time_off_conflicts FROM clinic_report_reader;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_report_branches TO clinic_report_reader;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_operations_report TO clinic_report_reader;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_revenue_report TO clinic_report_reader;
GRANT EXECUTE ON OBJECT::dbo.sp_clinic_inventory_report TO clinic_report_reader;
GO

/*=============================================================================
  20. KIỂM TRA SAU TRIỂN KHAI
=============================================================================*/

IF NOT EXISTS (SELECT 1 FROM sys.time_zone_info WHERE name=N'SE Asia Standard Time')
    THROW 53900, N'SQL Server không có múi giờ SE Asia Standard Time.', 1;

PRINT N'Đã triển khai schema PrivateClinicManagement thành công.';
PRINT N'Bước tiếp theo: DBA gọi dbo.sp_bootstrap_first_admin bằng password hash từ backend.';

SELECT
    (SELECT COUNT(*) FROM sys.tables WHERE schema_id=SCHEMA_ID(N'dbo')) AS table_count,
    (SELECT COUNT(*) FROM sys.views WHERE schema_id=SCHEMA_ID(N'dbo')) AS view_count,
    (SELECT COUNT(*) FROM sys.procedures WHERE schema_id=SCHEMA_ID(N'dbo')) AS procedure_count,
    (SELECT COUNT(*) FROM sys.triggers WHERE parent_class_desc='OBJECT_OR_COLUMN') AS trigger_count;
GO
