
/* Configuration Manager SQL Query for report installed applications on all computers */

DECLARE @CollectionID NVARCHAR(8) = 'NULL';  -- ex: 'SMS00001' ou NULL

;WITH Scope AS (
    /* Parc de r�f�rence : clients actifs, non obsol�tes
       + filtre collection si @CollectionID est renseign� */
    SELECT r.ResourceID, r.Name0
    FROM v_R_System AS r
    WHERE r.Client0 = 1
      AND r.Obsolete0 = 0
      AND r.Active0 = 1
      AND (
            @CollectionID IS NULL
            OR EXISTS (
                SELECT 1
                FROM v_FullCollectionMembership f
                WHERE f.ResourceID = r.ResourceID
                  AND f.CollectionID = @CollectionID
            )
          )
),
SW AS (
    /* Union inventaire ARP 32/64 + d�duplication par machine/produit/version */
    SELECT DISTINCT
        LTRIM(RTRIM(arp.Publisher0))   AS Editeur,
        LTRIM(RTRIM(arp.DisplayName0)) AS Produit,
        LTRIM(RTRIM(arp.Version0))     AS Version,
        arp.ResourceID
    FROM v_GS_ADD_REMOVE_PROGRAMS AS arp
    WHERE ISNULL(arp.DisplayName0,'') <> ''

    UNION ALL

    SELECT DISTINCT
        LTRIM(RTRIM(arp64.Publisher0))   AS Editeur,
        LTRIM(RTRIM(arp64.DisplayName0)) AS Produit,
        LTRIM(RTRIM(arp64.Version0))     AS Version,
        arp64.ResourceID
    FROM v_GS_ADD_REMOVE_PROGRAMS_64 AS arp64
    WHERE ISNULL(arp64.DisplayName0,'') <> ''
)
SELECT
    SW.Editeur,
    SW.Produit,
    SW.Version,
    COUNT(DISTINCT SW.ResourceID) AS Nb_Machines
FROM SW
JOIN Scope s
  ON s.ResourceID = SW.ResourceID
 -- Filtres facultatifs pour nettoyer le catalogue (d�commentez si besoin)
WHERE SW.Editeur NOT LIKE 'Intel%'
  AND SW.Editeur NOT LIKE 'HP'
  AND SW.Editeur NOT LIKE 'Fujitsu%'
  AND SW.Editeur NOT LIKE 'DisplayLink Corp.'
  AND SW.Editeur NOT LIKE 'Synaptics Incorporated'
  AND SW.Editeur NOT LIKE 'Sierra Wireless%'
  AND SW.Editeur NOT LIKE 'Brother Industries, Ltd.'
  AND SW.Editeur NOT LIKE 'Advanced Micro Devices, Inc.'
  AND SW.Editeur NOT LIKE 'Realtek%'
  AND SW.Editeur NOT LIKE 'Plantronics, Inc.'
  AND SW.Editeur NOT LIKE 'Panasonic%'
  AND SW.Editeur NOT LIKE 'NVIDIA%'
  AND SW.Editeur NOT LIKE 'VMware, Inc.'
  AND SW.Editeur NOT LIKE 'Veeam Software Group GmbH'
  AND SW.Editeur NOT LIKE 'Logitech'
  AND SW.Editeur NOT LIKE 'Lenovo%'
  AND SW.Produit NOT LIKE 'Package de pilotes Windows%'
  AND SW.Produit NOT LIKE 'Teams Machine-Wide Installer'
  AND SW.Produit NOT LIKE 'Microsoft Teams%'
  AND SW.Produit NOT LIKE '%Update for Microsoft%'
--  AND SW.Produit NOT LIKE 'Hotfix%'
AND s.Name0 like 'T%'
GROUP BY SW.Editeur, SW.Produit, SW.Version
ORDER BY SW.Editeur, SW.Produit, SW.Version;

