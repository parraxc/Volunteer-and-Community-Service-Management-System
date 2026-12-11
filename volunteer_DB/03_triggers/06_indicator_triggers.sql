DELIMITER $$

CREATE TRIGGER IndicatorValue_before_delete
BEFORE DELETE ON IndicatorValue
FOR EACH ROW
BEGIN
    SIGNAL SQLSTATE '45400'
        SET MESSAGE_TEXT = 'forbidden: indicator values cannot be deleted; set IsActive to FALSE instead';
END $$

CREATE TRIGGER IndicatorValue_before_update
BEFORE UPDATE ON IndicatorValue
FOR EACH ROW
BEGIN
    IF NOT (NEW.IndicatorName <=> OLD.IndicatorName)
       OR NOT (NEW.ValueCode <=> OLD.ValueCode) THEN
        SIGNAL SQLSTATE '45400'
            SET MESSAGE_TEXT = 'forbidden: the code of an indicator value cannot change; add a new value and retire this one';
    END IF;
END $$

DELIMITER ;