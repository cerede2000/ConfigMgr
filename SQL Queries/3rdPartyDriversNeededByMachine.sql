/* Configuration Manager SQL Query for report list of driver needed for machine from 3rd Party Catalog */

/* Param�tres */
DECLARE @ProductName       NVARCHAR(200) = N'Lenovo Updates'; -- CategoryTypeName='Product'
DECLARE @MachineName       NVARCHAR(128) = N'MachineName';     -- Nom NetBIOS. Mettre des % si LIKE
DECLARE @UseLike           BIT            = 0;                -- 0 = �galit� stricte ; 1 = LIKE
DECLARE @IncludeInstalled  BIT            = 0;                -- 1 = Required + Installed ; 0 = Required uniquement

SET NOCOUNT ON;
SET TRANSACTION ISOLATION LEVEL READ UNCOMMITTED;

DROP TABLE IF EXISTS #ProductCats, #EligibleCIs, #Targets;

/* 1) Cat�gories "Product" cibl�es */
DROP TABLE IF EXISTS #ProductCats;
CREATE TABLE #ProductCats (CategoryInstanceID INT PRIMARY KEY);
INSERT INTO #ProductCats(CategoryInstanceID)
SELECT DISTINCT ci.CategoryInstanceID
FROM v_CICategoryInfo_All AS ci
WHERE ci.CategoryTypeName    = 'Product'
  AND ci.CategoryInstanceName = @ProductName;

/* 2) Updates �ligibles (non expir�es, non superseded, derni�re r�vision, hors BIOS) */
DROP TABLE IF EXISTS #EligibleCIs;
CREATE TABLE #EligibleCIs (CI_ID INT PRIMARY KEY);
INSERT INTO #EligibleCIs(CI_ID)
SELECT DISTINCT c.CI_ID
FROM v_CICategories_All AS c
JOIN #ProductCats        AS pc ON pc.CategoryInstanceID = c.CategoryInstanceID
JOIN v_UpdateInfo        AS ui ON ui.CI_ID = c.CI_ID
WHERE ui.IsExpired    = 0
  AND ui.IsSuperseded = 0
  AND ui.IsLatest     = 1
  AND ui.Title NOT LIKE '%BIOS%';

/* 3) Cible machine (client actif, non obsol�te) */
DROP TABLE IF EXISTS #Targets;
CREATE TABLE #Targets (
    ResourceID INT PRIMARY KEY,
    Name0      NVARCHAR(128) NULL,
    Model0     NVARCHAR(128) NULL
);

INSERT INTO #Targets(ResourceID, Name0, Model0)
SELECT s.ResourceID, s.Name0, COALESCE(cs.Model0,N'Unknown')
FROM v_R_System AS s
LEFT JOIN v_GS_COMPUTER_SYSTEM AS cs ON cs.ResourceID = s.ResourceID
WHERE s.Client0   = 1
  AND s.Obsolete0 = 0
  AND (
        (@UseLike = 0 AND s.Name0 = @MachineName)
        OR
        (@UseLike = 1 AND s.Name0 LIKE @MachineName)
      );

/* 4) Liste des updates applicables pour la machine (Required + optionnellement Installed) */
SELECT
    t.ResourceID,
    t.Name0              AS NomMachine,
    t.Model0             AS Modele,
    ui.CI_ID,
    ui.CI_UniqueID,
    ui.Title,
    ui.ArticleID,
    ui.BulletinID,
    ui.DatePosted,
    ui.DateRevised,
    ucs.Status           AS ComplianceStatusCode,  -- 2=Required, 3=Installed
    CASE ucs.Status
        WHEN 2 THEN N'Required'
        WHEN 3 THEN N'Installed'
        WHEN 1 THEN N'NotRequired'
        WHEN 0 THEN N'Unknown'
        ELSE N'Autre'
    END                 AS ComplianceStatus
FROM #Targets AS t
JOIN v_Update_ComplianceStatusAll AS ucs ON ucs.ResourceID = t.ResourceID
JOIN #EligibleCIs AS e  ON e.CI_ID = ucs.CI_ID
JOIN v_UpdateInfo AS ui ON ui.CI_ID = ucs.CI_ID
WHERE (ucs.Status = 2 OR (@IncludeInstalled = 1 AND ucs.Status = 3))
ORDER BY
    CASE WHEN ucs.Status = 2 THEN 0 ELSE 1 END,  -- Required en premier
    ui.Title ASC
OPTION (RECOMPILE);

