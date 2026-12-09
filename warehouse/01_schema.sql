CREATE TABLE dim_date (
    date_key     INTEGER PRIMARY KEY,   
    full_date    DATE NOT NULL,
    year         INTEGER NOT NULL,
    quarter      INTEGER NOT NULL,
    year_quarter VARCHAR NOT NULL,      
    month        INTEGER NOT NULL,
    month_name   VARCHAR NOT NULL,
    day_of_week  INTEGER NOT NULL,
    day_name     VARCHAR NOT NULL
);

CREATE TABLE dim_volunteer (
    volunteer_id     INTEGER PRIMARY KEY,
    volunteer_name   VARCHAR NOT NULL,
    background_check BOOLEAN NOT NULL
);

CREATE TABLE dim_event (
    event_id         INTEGER PRIMARY KEY,
    event_name       VARCHAR NOT NULL,
    event_date       DATE NOT NULL,
    coordinator_id   INTEGER NOT NULL,
    coordinator_name VARCHAR NOT NULL
);

CREATE TABLE dim_shift (
    shift_id        INTEGER PRIMARY KEY,
    event_id        INTEGER NOT NULL,
    shift_role_code VARCHAR NOT NULL,
    shift_role      VARCHAR NOT NULL,   
    capacity        INTEGER NOT NULL,
    start_time      TIMESTAMP NOT NULL,
    end_time        TIMESTAMP NOT NULL,
    scheduled_hours DECIMAL(8,2) NOT NULL
);

CREATE TABLE fact_assignment (
    volunteer_id   INTEGER NOT NULL,
    shift_id       INTEGER NOT NULL,
    event_id       INTEGER NOT NULL,
    date_key       INTEGER NOT NULL,    
    status         VARCHAR NOT NULL,
    holds_seat     BOOLEAN NOT NULL,
    check_in       TIMESTAMP,
    check_out      TIMESTAMP,
    attended_hours DECIMAL(8,2),        
    approved_hours DECIMAL(8,2),        
    approved_at    TIMESTAMP,
    loaded_at      TIMESTAMP NOT NULL,
    PRIMARY KEY (volunteer_id, shift_id)
);

CREATE TABLE load_watermark (
    source_name VARCHAR PRIMARY KEY,
    last_value  TIMESTAMP NOT NULL,
    last_run    TIMESTAMP,
    rows_loaded BIGINT
);

CREATE SEQUENCE load_log_seq;

CREATE TABLE load_log (
    run_id          BIGINT DEFAULT nextval('load_log_seq'),
    run_finished    TIMESTAMP NOT NULL,
    source_name     VARCHAR NOT NULL,
    rows_loaded     BIGINT NOT NULL,
    watermark_after TIMESTAMP NOT NULL
);