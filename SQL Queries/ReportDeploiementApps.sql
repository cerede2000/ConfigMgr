/* Configuration Manager SQL Query for report deployed applications and packages */

SELECT
    CASE ds.FeatureType
        WHEN 1 THEN 'Application'
        WHEN 2 THEN 'Package (programme)'
        ELSE 'Autre'
    END                                              AS [Type de d�ploiement],

    ds.SoftwareName                                  AS [Nom application / package],

    ds.CreationTime                                  AS [Date de cr�ation du d�ploiement (UTC)],
    ds.DeploymentTime                                AS [Date de mise � disposition (UTC)],

    coll.CollectionName                              AS [Nom de la collection],
    coll.SiteID                                      AS [ID de la collection],

    CASE coll.CollectionType
        WHEN 1 THEN 'Collection Utilisateurs'
        WHEN 2 THEN 'Collection Appareils'
        ELSE 'Autre'
    END                                              AS [Type de collection],

    coll.LimitToCollectionName                       AS [Nom de la collection de filtrage],
    coll.LimitToCollectionID                         AS [ID de la collection de filtrage],

    coll.MemberCount                                 AS [Nombre de membres cibl�s]
FROM v_DeploymentSummary AS ds
INNER JOIN v_Collections  AS coll
        ON coll.SiteID = ds.CollectionID
WHERE
      ds.FeatureType IN (1, 2)          -- 1 = Application, 2 = Package/Programme
  AND ds.SoftwareName <> ''            -- on �vite les lignes �techniques� sans nom
  AND coll.CollectionType IN (1, 2)    -- 1 = User, 2 = Device
ORDER BY
    [Type de d�ploiement],
    [Nom application / package],
    [Nom de la collection],
    [Date de cr�ation du d�ploiement (UTC)] DESC;
