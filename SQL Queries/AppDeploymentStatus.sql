/* Configuration Manager SQL Query for report application deployment status */

DECLARE @ApplicationName NVARCHAR(256) = N'EMS';

;WITH AppStatus AS
(
    SELECT
        ad.AppName,
        ad.DTName,
        ad.CollectionName,
        ad.CollectionID,
        ad.AssignmentID,
        ad.MachineID,
        ad.MachineName,
        ad.UserName,           -- utilisateur cibl� (si d�ploiement user)
        ad.DeploymentIntent,
        ad.StatusType,
        ad.AppStatusType,
        ad.EnforcementState,
        ad.StartTime           -- horodatage li� au d�ploiement (niveau assignment/collection)
    FROM fn_AppDeploymentAssetDetails(1036) AS ad
    WHERE
          ad.AppName LIKE  '%' + @ApplicationName + '%'
),
PrimaryUDA AS
(
    SELECT
        umr.MachineResourceID,
        umr.UniqueUserName,
        umr.CreationTime,
        ROW_NUMBER() OVER
        (
            PARTITION BY umr.MachineResourceID
            ORDER BY umr.CreationTime DESC  -- on garde la relation active la plus r�cente
        ) AS RN
    FROM v_UserMachineRelationship AS umr
    WHERE
        umr.RelationActive = 1              -- uniquement les relations UDA actives
)
SELECT
    a.AppName                               AS [Application],
    a.DTName                                AS [Deployment Type],

    a.CollectionName                        AS [Collection],
    a.CollectionID                          AS [CollectionID],

    CASE coll.CollectionType
        WHEN 1 THEN N'Utilisateur'
        WHEN 2 THEN N'Machine'
        ELSE N'Autre / inconnu'
    END                                     AS [Type de d�ploiement],

    a.AssignmentID                          AS [AssignmentID],

    a.MachineName                           AS [Machine (fonction)],
    vrs.Name0                               AS [Machine (v_R_System)],

    a.UserName                              AS [Utilisateur cibl� (d�ploiement)],

    pu.Unique_User_Name0                    AS [Primary user login],
    pu.Full_User_Name0                      AS [Primary user nom complet],

    CASE a.DeploymentIntent
        WHEN 1 THEN N'Requis'
        WHEN 2 THEN N'Disponible'
        WHEN 3 THEN N'Simulation'
        ELSE N'Autre'
    END                                     AS [Intent de d�ploiement],

    CASE a.StatusType
        WHEN 1 THEN N'Succ�s'
        WHEN 2 THEN N'En cours'
        WHEN 3 THEN N'Conditions non remplies'
        WHEN 4 THEN N'Inconnu'
        WHEN 5 THEN N'Erreur'
        ELSE N'Autre'
    END                                     AS [Statut (fonction)],

    --a.StatusType                            AS [StatusType brut],
    --a.AppStatusType                         AS [AppStatusType brut],
    --a.EnforcementState                      AS [EnforcementState brut],
	CASE 
        WHEN a.EnforcementState BETWEEN 1000 AND 1999 THEN N'Succ�s'
        WHEN a.EnforcementState BETWEEN 2000 AND 2999 THEN N'En cours'
        WHEN a.EnforcementState BETWEEN 3000 AND 3999 THEN N'Conditions non remplies'
        WHEN a.EnforcementState BETWEEN 4000 AND 4999 THEN N'Inconnu'
        WHEN a.EnforcementState BETWEEN 5000 AND 5999 THEN N'Erreur'
        ELSE N'Autre'
    END,

    a.StartTime                             AS [Date de d�ploiement (StartTime)],
    vgos.Caption0                           AS [OS],

    a.MachineID                             AS [ResourceID]
FROM AppStatus AS a
    /* Primary user unique par machine (UDA) */
    LEFT JOIN PrimaryUDA AS p
        ON  p.MachineResourceID = a.MachineID
        AND p.RN = 1                       -- <<< un seul primary user par machine
    LEFT JOIN v_R_User AS pu
        ON pu.Unique_User_Name0 = p.UniqueUserName

    /* Machine */
    LEFT JOIN v_R_System AS vrs
        ON vrs.ResourceID = a.MachineID
    LEFT JOIN v_GS_OPERATING_SYSTEM AS vgos
        ON vgos.ResourceID = a.MachineID

    /* Type de collection = type de d�ploiement (User / Device) */
    LEFT JOIN v_Collections AS coll
        ON coll.SiteID = a.CollectionID    -- CollectionID c�t� fonction = SiteID c�t� vues
ORDER BY
    a.StartTime DESC,
    vrs.Name0 ASC;
