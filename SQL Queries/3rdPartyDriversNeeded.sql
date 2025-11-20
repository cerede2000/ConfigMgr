/* Configuration Manager SQL Query for report number of driver needed from 3rd Party Catalog */

/* Param�tres */
DECLARE @ProductName  NVARCHAR(200) = N'Lenovo Updates'; -- CategoryTypeName='Product'
DECLARE @CollectionID NVARCHAR(8)   = N'NULL';              -- ex: 'SMS00001' ; NULL = toutes

SET NOCOUNT ON;
SET TRANSACTION ISOLATION LEVEL READ UNCOMMITTED; -- r�duit les blocages (dirty reads possibles)

DROP TABLE IF EXISTS #ProductCats, #EligibleCIs, #Targets, #Pairs;

/* 1) Cat�gories "Product" cibl�es */
CREATE TABLE #ProductCats (CategoryInstanceID INT PRIMARY KEY);
INSERT INTO #ProductCats(CategoryInstanceID)
SELECT DISTINCT ci.CategoryInstanceID
FROM v_CICategoryInfo_All AS ci
WHERE ci.CategoryTypeName = 'Product'
  AND ci.CategoryInstanceName = @ProductName;

/* 2) Updates �ligibles (r�duction tr�s t�t) */
CREATE TABLE #EligibleCIs (CI_ID INT PRIMARY KEY);
INSERT INTO #EligibleCIs(CI_ID)
SELECT DISTINCT c.CI_ID
FROM v_CICategories_All AS c
JOIN #ProductCats        AS pc ON pc.CategoryInstanceID = c.CategoryInstanceID
JOIN v_UpdateInfo        AS ui ON ui.CI_ID = c.CI_ID
WHERE ui.IsExpired    = 0
  AND ui.IsSuperseded = 0
  AND ui.IsLatest     = 1
  AND ui.Title NOT LIKE '%BIOS%';   -- si collation sensible � la casse, adaptez si besoin

/* 3) Cible machines (client actif, non obsol�te, optionnelle collection) */
CREATE TABLE #Targets (
    ResourceID INT PRIMARY KEY,
    Name0      NVARCHAR(128) NULL,
    Model0     NVARCHAR(128) NULL
);

IF @CollectionID IS NULL
BEGIN
    INSERT INTO #Targets(ResourceID, Name0, Model0)
    SELECT s.ResourceID, s.Name0, COALESCE(cs.Model0, N'Unknown')
    FROM v_R_System AS s
    LEFT JOIN v_GS_COMPUTER_SYSTEM AS cs ON cs.ResourceID = s.ResourceID
    WHERE s.Client0 = 1
      AND s.Obsolete0 = 0;
END
ELSE
BEGIN
    INSERT INTO #Targets(ResourceID, Name0, Model0)
    SELECT s.ResourceID, s.Name0, COALESCE(cs.Model0, N'Unknown')
    FROM v_FullCollectionMembership AS f
    JOIN v_R_System AS s                ON s.ResourceID = f.ResourceID
    LEFT JOIN v_GS_COMPUTER_SYSTEM AS cs ON cs.ResourceID = s.ResourceID
    WHERE f.CollectionID = @CollectionID
      AND s.Client0 = 1
      AND s.Obsolete0 = 0;
END

/* 4) Paires r�ellement Required pour ces machines et ces CIs (d�doublonn�es) */
CREATE TABLE #Pairs (
    ResourceID INT NOT NULL,
    CI_ID      INT NOT NULL,
    CONSTRAINT PK_Pairs PRIMARY KEY (ResourceID, CI_ID)
);

INSERT INTO #Pairs(ResourceID, CI_ID)
SELECT ucs.ResourceID, ucs.CI_ID
FROM v_Update_ComplianceStatusAll AS ucs  -- si absent, utilisez v_UpdateComplianceStatus
JOIN #Targets     AS t ON t.ResourceID = ucs.ResourceID
JOIN #EligibleCIs AS e ON e.CI_ID      = ucs.CI_ID
WHERE ucs.Status = 2;  -- Required

/* 5) Agr�gat par machine + infos d'affichage */
SELECT
    t.ResourceID,
    t.Name0          AS NomMachine,
    t.Model0         AS Modele,
    COUNT(p.CI_ID)   AS NbUpdatesRequired
FROM #Targets AS t
JOIN #Pairs   AS p ON p.ResourceID = t.ResourceID
GROUP BY t.ResourceID, t.Name0, t.Model0
ORDER BY NbUpdatesRequired DESC, NomMachine ASC
OPTION (RECOMPILE);  -- bon plan si @ProductName/@CollectionID varient souvent
