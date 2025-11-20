/* Configuration Manager SQL Query for report disk size and free space */

SELECT
    rs.Name0                              AS NomPoste,
    cs.Manufacturer0                      AS Fabricant,
    CASE cs.Manufacturer0
		WHEN 'LENOVO' THEN csp.Version0
		ELSE csp.Name0
	END                             AS Model,
    -- os.                       AS Lecteur_OS,
    CAST(ld.Size0 / 1024.0  AS DECIMAL(10,2)) AS Taille_Vol_OS,
    CAST(ld.FreeSpace0 / 1024.0 AS DECIMAL(10,2)) AS Libre_Vol_OS,
    CAST((ld.FreeSpace0 * 100.0) / NULLIF(ld.Size0, 0) AS DECIMAL(5,2)) AS Libre_Prc_OS
FROM v_R_System              AS rs
JOIN v_GS_COMPUTER_SYSTEM    AS cs   ON cs.ResourceID = rs.ResourceID
LEFT JOIN v_GS_COMPUTER_SYSTEM_PRODUCT AS csp ON csp.ResourceID = rs.ResourceID  -- Win32_ComputerSystemProduct (System Product)
JOIN v_GS_OPERATING_SYSTEM   AS os   ON os.ResourceID = rs.ResourceID
JOIN v_GS_LOGICAL_DISK       AS ld   ON ld.ResourceID = rs.ResourceID
                                     AND ld.DeviceID0 = 'C:' 
where rs.Name0 like 'N%'
order by 1

-- select * from v_GS_LOGICAL_DISK