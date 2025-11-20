/* Configuration Manager SQL Query for report W11 compatibility status */

SET NOCOUNT ON;

;WITH UEI AS (
    SELECT
        u.ResourceID,
        u.Version0,
        u.UpgExProp0,
        u.UpgExU0,
        u.Reason0,
        u.TimeStamp0,
        CASE u.Version0
            WHEN 'CO21H2' THEN 1
            WHEN 'NI22H2' THEN 2
            WHEN 'NI23H2' THEN 3
            WHEN 'GE24H2' THEN 4
            WHEN 'GE25H2' THEN 5
            ELSE 0
        END AS VersionRank
    FROM v_GS_UPGRADE_EXPERIENCE_INDICATORS AS u
    WHERE u.Version0 IN ('CO21H2','NI22H2','NI23H2','GE24H2','GE25H2')
),
Pick AS (
    SELECT *,
           ROW_NUMBER() OVER (
               PARTITION BY ResourceID
               ORDER BY VersionRank DESC, TimeStamp0 DESC
           ) AS rn
    FROM UEI
),
PickTop AS (
    SELECT * FROM Pick WHERE rn = 1
)
SELECT
    rs.Name0                                           AS [Nom machine],
    CASE WHEN rs.Client0 = 1 THEN 'Oui' ELSE 'Non' END AS [Agent SCCM],
    cs.Manufacturer0                                   AS [Marque],
    CASE 
        WHEN UPPER(cs.Manufacturer0) LIKE 'LENOVO%' THEN csp.Version0
        ELSE COALESCE(csp.Name0, cs.Model0)
    END                                                AS [Mod�le],
    os.Caption0                                        AS [OS actuel],
    os.BuildNumber0                                    AS [Build actuelle],
    p.Version0                                         AS [Upgrade to],
    -- Statut de compatibilit� enrichi (inclut le cas "Sans inventaire")
    CASE 
        WHEN p.ResourceID IS NULL THEN 'Sans inventaire compatibilit� W11'
        WHEN p.UpgExProp0='Green' AND p.UpgExU0='Green' THEN 'Compatible'
        WHEN (p.UpgExProp0 IN ('Yellow','Orange') OR p.UpgExU0 IN ('Yellow','Orange'))
             AND (
                 CASE 
                     WHEN rc.ReasonClean IS NULL THEN NULL
                     WHEN LTRIM(RTRIM(UPPER(rc.ReasonClean)))='NONE' THEN NULL
                     ELSE LTRIM(RTRIM(rc.ReasonClean))
                 END
             ) IS NULL
             THEN 'Compatible (exp�rience potentiellement d�grad�e)'
        ELSE 'Non compatible'
    END                                                AS [Compatible Windows 11],
    p.UpgExProp0                                       AS [Indicateur propri�t�],
    p.UpgExU0                                          AS [Indicateur U],
    -- Reason nettoy�e (sans virgule finale ; "None" -> NULL)
    CASE 
        WHEN rc.ReasonClean IS NULL THEN NULL
        WHEN LTRIM(RTRIM(UPPER(rc.ReasonClean)))='NONE' THEN NULL
        ELSE rc.ReasonClean
    END                                                AS [Reason],
    -- Action possible : Red sans "CpuFms"
    CASE 
        WHEN p.ResourceID IS NOT NULL 
             AND (p.UpgExProp0='Red' OR p.UpgExU0='Red')
             AND CHARINDEX('CpuFms', COALESCE(rc.ReasonClean,'')) = 0
        THEN 'Oui' ELSE 'Non'
    END                                                AS [Action possible],
    CAST(ld.Size0 / 1024.0  AS DECIMAL(10,2))          AS [Taille_Volume_C_Gio],
    CAST(ld.FreeSpace0 / 1024.0 AS DECIMAL(10,2))      AS [Libre_C_Gio],
    CAST((ld.FreeSpace0 * 100.0) / NULLIF(ld.Size0,0) AS DECIMAL(5,2))
                                                       AS [Libre_C_%]
FROM v_R_System AS rs
LEFT JOIN PickTop                         AS p   ON p.ResourceID = rs.ResourceID
OUTER APPLY (
    SELECT CASE 
             WHEN p.Reason0 IS NULL THEN NULL
             WHEN RIGHT(p.Reason0,1)=',' THEN LEFT(p.Reason0, LEN(p.Reason0)-1)
             ELSE p.Reason0
           END AS ReasonClean
) AS rc
LEFT JOIN v_GS_OPERATING_SYSTEM          AS os  ON os.ResourceID  = rs.ResourceID
LEFT JOIN v_GS_COMPUTER_SYSTEM           AS cs  ON cs.ResourceID  = rs.ResourceID
LEFT JOIN v_GS_COMPUTER_SYSTEM_PRODUCT   AS csp ON csp.ResourceID = rs.ResourceID
LEFT JOIN v_GS_LOGICAL_DISK              AS ld  ON ld.ResourceID  = rs.ResourceID
                                              AND ld.DeviceID0   = 'C:'
WHERE rs.Name0 Like 'N%'
ORDER BY rs.Name0;
