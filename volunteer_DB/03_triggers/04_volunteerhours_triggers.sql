DELIMITER $$

CREATE TRIGGER prevent_volunteerhours_update
BEFORE UPDATE ON VolunteerHours
FOR EACH ROW
BEGIN
    SIGNAL SQLSTATE '45400' 
    SET MESSAGE_TEXT = 'Forbidden: Approved hours cannot be changed';
END  $$

CREATE TRIGGER prevent_volunteerhours_delete
BEFORE DELETE ON VolunteerHours
FOR EACH ROW
BEGIN
    SIGNAL SQLSTATE '45400' 
    SET MESSAGE_TEXT = 'Forbidden: Approved hours cannot be deleted';
END  $$


DELIMITER ;
