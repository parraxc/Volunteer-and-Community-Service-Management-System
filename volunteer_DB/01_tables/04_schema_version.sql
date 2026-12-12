-- This table is not audited: it is the record of the schema, not business data,
-- and audit/generate_history.py excludes it.
CREATE TABLE SchemaVersion (
    Version     INT          NOT NULL,
    Description VARCHAR(200) NOT NULL,
    AppliedAt   DATETIME(6)  NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    GitCommit   CHAR(40)     NULL,
    Checksum    CHAR(64)     NULL,
    PRIMARY KEY (Version)
) ENGINE=InnoDB;

INSERT INTO SchemaVersion (Version, Description)
VALUES (1, 'baseline: tables, reference data, audit, routines, triggers, roles');
