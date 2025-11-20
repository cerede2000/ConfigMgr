/* Configuration Manager SQL Query for monitoring Task Sequence deployment status */
DECLARE @MaxHours  INT       = 3;                             -- timeout InProgress (heures)
DECLARE @SinceUTC  DATETIME  = DATEADD(DAY, -7, GETUTCDATE());-- fen�tre d�analyse (UTC)
DECLARE @NowUTC    DATETIME  = GETUTCDATE();
DECLARE @ParisTZ   sysname   = N'Romance Standard Time';      -- Europe/Paris

WITH Ordered AS (
    SELECT
        v.ResourceID, v.AdvertisementID, v.ExecutionTime, v.Step,
        v.ActionName, v.GroupName,
        v.LastStatusMessageID, v.LastStatusMessageIDName, v.ExitCode, v.ActionOutput,
        LEAD(v.Step)          OVER (PARTITION BY v.ResourceID, v.AdvertisementID ORDER BY v.ExecutionTime) AS NextStep,
        LEAD(v.ExecutionTime) OVER (PARTITION BY v.ResourceID, v.AdvertisementID ORDER BY v.ExecutionTime) AS NextTime
    FROM v_TaskExecutionStatus AS v
),
Starts AS (
    -- D�but STRICT : 11140 + Step=0 puis �v�nement suivant Step=0
    SELECT o.ResourceID, o.AdvertisementID, StartTime = o.NextTime
    FROM Ordered AS o
    WHERE o.LastStatusMessageID = 11140 AND o.Step = 0 AND o.NextStep = 0 AND o.NextTime IS NOT NULL
),
Runs AS (
    SELECT
        s.ResourceID, s.AdvertisementID, s.StartTime,
        ROW_NUMBER() OVER (PARTITION BY s.ResourceID, s.AdvertisementID ORDER BY s.StartTime) AS RunNumber,
        LEAD(s.StartTime) OVER (PARTITION BY s.ResourceID, s.AdvertisementID ORDER BY s.StartTime) AS NextStartTime
    FROM Starts AS s
)
SELECT
    r.ResourceID,
    rs.Name0                                    AS ComputerName,
    adv.PackageID                                AS TSID,
    COALESCE(tsp.Name, p.Name)                   AS TSName,
    r.RunNumber,

    -- Heures de d�but/fin en UTC (technique) + affichage local Paris
    r.StartTime                                  AS TSStartTime,                                   -- UTC
    CAST((r.StartTime AT TIME ZONE 'UTC'
                     AT TIME ZONE @ParisTZ) AS datetime2(0)) AS TSStartTimeLocal,                 -- Local
    Eval.EffectiveEndTime                        AS TSEndTime,                                    -- UTC
    CASE WHEN Eval.EffectiveEndTime IS NOT NULL
         THEN CAST((Eval.EffectiveEndTime AT TIME ZONE 'UTC'
                                   AT TIME ZONE @ParisTZ) AS datetime2(0))
    END                                          AS TSEndTimeLocal,                               -- Local

    CASE
        WHEN Eval.EndReason = 11143 THEN 'Success'
        WHEN Eval.EndReason = 11141 THEN 'Error'
        WHEN Eval.EndReason IN (-1, -2) THEN 'Canceled'
        ELSE 'In Progress'
    END                                          AS RunStatus,

    -- Progress (%) uniquement pour InProgress
    CASE
        WHEN Eval.EndReason IS NULL AND TSDef.TSMaxStep > 0
        THEN CAST(100.0 * ISNULL(LastName.LastStep, 0) / TSDef.TSMaxStep AS DECIMAL(5,2))
        ELSE NULL
    END                                          AS ProgressPercent,

    -- Nom de la step en cours (InProgress)
    CASE WHEN Eval.EndReason IS NULL THEN COALESCE(Names.CurrStepName, Names.LastAnyName) END AS CurrentStepName,

    -- Step d�arr�t (n�) pour Error/Cancel
    CASE
        WHEN Eval.EndReason = 11141 THEN ISNULL(NULLIF(EndEvt.EndStep, 0), LastName.LastStep)
        WHEN Eval.EndReason IN (-1, -2) THEN LastName.LastStep
        ELSE NULL
    END                                          AS StopStepNumber,

    -- Step d�arr�t (nom) pour Error/Cancel
    CASE
        WHEN Eval.EndReason = 11141 THEN COALESCE(Names.EndEvtName, Names.LastAnyName, Names.LastStepName)
        WHEN Eval.EndReason IN (-1, -2) THEN COALESCE(Names.LastStepName, Names.LastAnyName)
        ELSE NULL
    END                                          AS StopStepName,

    -- D�tails d��chec (11141)
    CASE WHEN Eval.EndReason = 11141 THEN EndEvt.EndMsgName END AS ErrorMessage,
    CASE WHEN Eval.EndReason = 11141 THEN EndEvt.ExitCode   END AS ErrorCode,

    -- Sortie de l�action (erreur/cancel)
    CASE
        WHEN Eval.EndReason = 11141 THEN COALESCE(EndEvt.EndActionOutput, AnyName.LastAnyOutput, LastName.LastStepOutput)
        WHEN Eval.EndReason IN (-1, -2) THEN COALESCE(AnyName.LastAnyOutput, LastName.LastStepOutput)
        ELSE NULL
    END                                          AS LastActionOutput,

    -- Dur�es (calcul�es en UTC donc justes)
    DATEDIFF(SECOND, r.StartTime, COALESCE(Eval.EffectiveEndTime, @NowUTC)) AS DurationSeconds,
    CONVERT(char(8), DATEADD(SECOND, DATEDIFF(SECOND, r.StartTime, COALESCE(Eval.EffectiveEndTime, @NowUTC)), 0), 108) AS DurationHHMMSS,

    Steps.UniqueSteps                            AS StepsPlayedDistinct
FROM Runs AS r
LEFT JOIN v_R_System            AS rs  ON rs.ResourceID = r.ResourceID
LEFT JOIN v_Advertisement       AS adv ON adv.AdvertisementID = r.AdvertisementID
LEFT JOIN v_TaskSequencePackage AS tsp ON tsp.PackageID       = adv.PackageID
LEFT JOIN v_Package             AS p   ON p.PackageID         = adv.PackageID

-- Fin (11141/11143) + infos associ�es
OUTER APPLY (
    SELECT TOP (1)
        e.ExecutionTime           AS EndTime,
        e.LastStatusMessageID     AS EndMsgID,
        e.LastStatusMessageIDName AS EndMsgName,
        e.ExitCode,
        e.Step                    AS EndStep,
        e.ActionName              AS EndActionName,
        e.GroupName               AS EndGroupName,
        e.ActionOutput            AS EndActionOutput
    FROM v_TaskExecutionStatus AS e
    WHERE e.ResourceID      = r.ResourceID
      AND e.AdvertisementID = r.AdvertisementID
      AND e.ExecutionTime  >= r.StartTime
      AND (r.NextStartTime IS NULL OR e.ExecutionTime <= r.NextStartTime)
      AND e.LastStatusMessageID IN (11141, 11143)
    ORDER BY e.ExecutionTime ASC
) AS EndEvt

-- Fin effective / raison (r�elle, relaunch, timeout)
CROSS APPLY (
    SELECT
        EffectiveEndTime =
            CASE
                WHEN EndEvt.EndTime IS NOT NULL THEN EndEvt.EndTime
                WHEN r.NextStartTime IS NOT NULL THEN r.NextStartTime
                WHEN DATEDIFF(HOUR, r.StartTime, @NowUTC) >= @MaxHours THEN @NowUTC
                ELSE NULL
            END,
        EndReason =
            CASE
                WHEN EndEvt.EndTime IS NOT NULL THEN EndEvt.EndMsgID     -- 11143 / 11141
                WHEN r.NextStartTime IS NOT NULL THEN -1                -- canceled (relaunch)
                WHEN DATEDIFF(HOUR, r.StartTime, @NowUTC) >= @MaxHours THEN -2 -- canceled (timeout)
                ELSE NULL
            END
) AS Eval

-- Total de steps de la TS (succ�s prioritaire, sinon max observ�)
CROSS APPLY (
    SELECT TSMaxStep =
        COALESCE(
            (SELECT MAX(fin.Step)
             FROM v_TaskExecutionStatus AS fin
             JOIN v_Advertisement AS a2 ON a2.AdvertisementID = fin.AdvertisementID
             WHERE a2.PackageID = adv.PackageID AND fin.LastStatusMessageID = 11143 AND fin.Step > 0),
            (SELECT MAX(fin2.Step)
             FROM v_TaskExecutionStatus AS fin2
             JOIN v_Advertisement AS a3 ON a3.AdvertisementID = fin2.AdvertisementID
             WHERE a3.PackageID = adv.PackageID AND fin2.Step > 0),
            0
        )
) AS TSDef

-- Dernier enregistrement du run avec ActionName non vide (peu importe Step)
OUTER APPLY (
    SELECT TOP (1)
        e4.ExecutionTime  AS LastAnyTime,
        e4.ActionName     AS LastAnyActionName,
        e4.ActionOutput   AS LastAnyOutput
    FROM v_TaskExecutionStatus AS e4
    WHERE e4.ResourceID      = r.ResourceID
      AND e4.AdvertisementID = r.AdvertisementID
      AND e4.ExecutionTime  >= r.StartTime
      AND (
            (Eval.EffectiveEndTime IS NOT NULL AND e4.ExecutionTime <= Eval.EffectiveEndTime)
         OR (Eval.EffectiveEndTime IS NULL     AND (r.NextStartTime IS NULL OR e4.ExecutionTime <= r.NextStartTime))
          )
      AND NULLIF(LTRIM(RTRIM(e4.ActionName)), '') IS NOT NULL
    ORDER BY e4.ExecutionTime DESC
) AS AnyName

-- Dernier step > 0 atteint (pour % et fallback)
OUTER APPLY (
    SELECT TOP (1)
        e2.Step           AS LastStep,
        e2.ActionName,
        e2.GroupName,
        e2.ActionOutput   AS LastStepOutput,
        e2.ExecutionTime  AS LastStepTime
    FROM v_TaskExecutionStatus AS e2
    WHERE e2.ResourceID      = r.ResourceID
      AND e2.AdvertisementID = r.AdvertisementID
      AND e2.Step > 0
      AND e2.ExecutionTime >= r.StartTime
      AND (
            (Eval.EffectiveEndTime IS NOT NULL AND e2.ExecutionTime <= Eval.EffectiveEndTime)
         OR (Eval.EffectiveEndTime IS NULL     AND (r.NextStartTime IS NULL OR e2.ExecutionTime <= r.NextStartTime))
      )
    ORDER BY e2.Step DESC, e2.ExecutionTime DESC
) AS LastName

-- Step en cours (dernier event Step>0 jusqu�� @NowUTC)
OUTER APPLY (
    SELECT TOP (1)
        e5.Step        AS CurrStep,
        e5.ActionName  AS CurrActionName,
        e5.GroupName   AS CurrGroupName
    FROM v_TaskExecutionStatus AS e5
    WHERE e5.ResourceID      = r.ResourceID
      AND e5.AdvertisementID = r.AdvertisementID
      AND e5.Step > 0
      AND e5.ExecutionTime  >= r.StartTime
      AND e5.ExecutionTime  <= COALESCE(Eval.EffectiveEndTime, @NowUTC)
    ORDER BY e5.ExecutionTime DESC, e5.Step DESC
) AS CurrStep

-- Noms lisibles (�v�nement d�erreur / dernier step / dernier any / step en cours)
CROSS APPLY (
    SELECT
        EndEvtName =
            CASE
                WHEN NULLIF(LTRIM(RTRIM(EndEvt.EndActionName)), '') IS NOT NULL
                     AND NULLIF(LTRIM(RTRIM(EndEvt.EndGroupName)), '')  IS NOT NULL
                    THEN LTRIM(RTRIM(EndEvt.EndActionName)) + ' (groupe: ' + LTRIM(RTRIM(EndEvt.EndGroupName)) + ')'
                ELSE COALESCE(
                        NULLIF(LTRIM(RTRIM(EndEvt.EndActionName)), ''),
                        NULLIF(LTRIM(RTRIM(EndEvt.EndGroupName)), '')
                     )
            END,
        LastStepName =
            CASE
                WHEN NULLIF(LTRIM(RTRIM(LastName.ActionName)), '') IS NOT NULL
                     AND NULLIF(LTRIM(RTRIM(LastName.GroupName)), '')  IS NOT NULL
                    THEN LTRIM(RTRIM(LastName.ActionName)) + ' (groupe: ' + LTRIM(RTRIM(LastName.GroupName)) + ')'
                ELSE COALESCE(
                        NULLIF(LTRIM(RTRIM(LastName.ActionName)), ''),
                        NULLIF(LTRIM(RTRIM(LastName.GroupName)), '')
                     )
            END,
        LastAnyName = NULLIF(LTRIM(RTRIM(AnyName.LastAnyActionName)), ''),
        CurrStepName =
            CASE
                WHEN NULLIF(LTRIM(RTRIM(CurrStep.CurrActionName)), '') IS NOT NULL
                     AND NULLIF(LTRIM(RTRIM(CurrStep.CurrGroupName)), '')  IS NOT NULL
                    THEN LTRIM(RTRIM(CurrStep.CurrActionName)) + ' (groupe: ' + LTRIM(RTRIM(CurrStep.CurrGroupName)) + ')'
                ELSE COALESCE(
                        NULLIF(LTRIM(RTRIM(CurrStep.CurrActionName)), ''),
                        NULLIF(LTRIM(RTRIM(CurrStep.CurrGroupName)), '')
                     )
            END
) AS Names

-- �tapes distinctes > 0
OUTER APPLY (
    SELECT COUNT(DISTINCT e3.Step) AS UniqueSteps
    FROM v_TaskExecutionStatus AS e3
    WHERE e3.ResourceID      = r.ResourceID
      AND e3.AdvertisementID = r.AdvertisementID
      AND e3.ExecutionTime >= r.StartTime
      AND (
            (Eval.EffectiveEndTime IS NOT NULL AND e3.ExecutionTime <= Eval.EffectiveEndTime)
         OR (Eval.EffectiveEndTime IS NULL     AND (r.NextStartTime IS NULL OR e3.ExecutionTime <= r.NextStartTime))
      )
      AND e3.Step > 0
) AS Steps

WHERE r.StartTime >= @SinceUTC
ORDER BY r.StartTime DESC, rs.Name0, TSName, r.RunNumber;
