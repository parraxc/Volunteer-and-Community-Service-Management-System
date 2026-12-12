DELIMITER $$

CREATE FUNCTION fn_indicator_check (
    p_table  VARCHAR(64),
    p_column VARCHAR(64),
    p_code   VARCHAR(40)
)
RETURNS VARCHAR(10)
READS SQL DATA
SQL SECURITY DEFINER
COMMENT 'schema_version=1'
BEGIN
    DECLARE v_indicator VARCHAR(40);
    DECLARE v_active    BOOLEAN;

    SELECT IndicatorName INTO v_indicator
    FROM IndicatorBinding
    WHERE TableName = p_table AND ColumnName = p_column;

    IF v_indicator IS NULL THEN
        RETURN 'UNBOUND';
    END IF;

    SELECT IsActive INTO v_active
    FROM IndicatorValue
    WHERE IndicatorName = v_indicator
      AND ValueCode = p_code COLLATE utf8mb4_bin;

    IF v_active IS NULL THEN
        RETURN 'UNKNOWN';
    END IF;

    IF v_active IS NOT TRUE THEN
        RETURN 'INACTIVE';
    END IF;

    RETURN 'OK';
END $$

DELIMITER ;