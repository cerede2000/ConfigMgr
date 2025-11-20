/* Configuration Manager SQL Query for report deploy application */

WITH Apps AS (
    SELECT
        f.CI_UniqueID,
        f.DisplayName,
        f.SoftwareVersion,
        f.Manufacturer
    FROM fn_ListLatestApplicationCIs(1036) AS f   -- 1036 = fr-FR (mets 1033 pour en-US)
),
AppsCI AS (
    SELECT
        ci.CI_ID,
        a.CI_UniqueID,
        a.DisplayName,
        a.SoftwareVersion,
        a.Manufacturer,
        ci.IsEnabled,
        ci.IsExpired,
        ci.IsSuperseded
    FROM Apps a
    JOIN v_ConfigurationItems ci
      ON ci.CI_UniqueID = a.CI_UniqueID
     AND ci.IsLatest = 1   -- on reste sur la derni�re r�vision
     -- Pas de filtre CIType_ID ici : la fonction renvoie d�j� les Applications
)

select * from (
	SELECT
		w.DisplayName                AS Application,
		NULLIF(w.SoftwareVersion,'') AS Version,
		NULLIF(w.Manufacturer,'')    AS Publisher,
		CASE
			WHEN w.IsExpired    = 1 THEN N'Expir�e'
			WHEN w.IsSuperseded = 1 THEN N'Supplant�e'
			WHEN w.IsEnabled    = 1 THEN N'Activ�e'
			ELSE                       N'D�sactiv�e'
		END AS Etat,
		-- D�ploiements actifs = assignment dont la fen�tre est en cours
		COUNT(DISTINCT CASE
			WHEN (asg.StartTime IS NULL OR asg.StartTime <= GETUTCDATE())
			 AND (asg.ExpirationTime IS NULL OR asg.ExpirationTime > GETUTCDATE())
			THEN asg.AssignmentID END) AS DeploiementsActifs,
		COUNT(DISTINCT aci.AssignmentID) AS DeploiementsTotaux
	FROM AppsCI w
	LEFT JOIN v_CIAssignmentToCI aci
	  ON aci.CI_ID = w.CI_ID
	LEFT JOIN v_CIAssignment asg
	  ON asg.AssignmentID = aci.AssignmentID
	GROUP BY
		w.DisplayName, w.SoftwareVersion, w.Manufacturer,
		w.IsExpired, w.IsSuperseded, w.IsEnabled
	-- ORDER BY Application, Version;
) t1
where Etat = 'Activ�e' and DeploiementsActifs > 0