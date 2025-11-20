/* Configuration Manager SQL Query for monitor Task Sequence deployment from status messages */

DECLARE @MaxHours   INT       = 3;                             -- timeout InProgress (heures)
DECLARE @SinceUTC   DATETIME  = DATEADD(DAY, -3, GETUTCDATE());-- fen�tre d�analyse (UTC)
DECLARE @NowUTC     DATETIME  = GETUTCDATE();
DECLARE @ParisTZ    sysname   = N'Romance Standard Time';      -- affichage local Europe/Paris

WITH Src AS (
    SELECT
        s.RecordID,
        s.MachineID,
        s.MachineName,
        s.Component,
        s.[Time],                                -- on traite comme UTC
        s.Severity,
        s.MessageID,
        s.Win32Error,
        s.InsStrValue1,                          -- Step (num�ro)
        s.InsStrValue2,                          -- ActionName
        s.InsStrValue3,                          -- GroupName
        s.InsStrValue4,
        s.InsStrValue5,
        s.InsStrValue6,
        s.InsStrValue7,
        s.InsStrValue8,
        s.InsStrValue9,
        s.InsStrValue10,
        TRY_CONVERT(int, s.InsStrValue1) AS StepNo
    FROM vStatusMessagesWithStrings s
    WHERE s.Component IN (N'Task Sequence Manager', N'Task Sequence Engine', N'Task Sequence Action')
      AND s.[Time] >= @SinceUTC
),
Ordered AS (
    SELECT
        x.*,
        LEAD(x.MessageID) OVER (PARTITION BY x.MachineID ORDER BY x.[Time], x.RecordID) AS NextMsgID,
        LEAD(x.[Time])    OVER (PARTITION BY x.MachineID ORDER BY x.[Time], x.RecordID) AS NextTime
    FROM Src x
),
Starts AS (
    -- D�but strict: 11140 imm�diatement suivi de 11144
    SELECT
        o.MachineID,
        o.MachineName,
        StartTime = o.NextTime
    FROM Ordered o
    WHERE o.MessageID = 11140
      AND o.NextMsgID = 11144
      AND o.NextTime IS NOT NULL
),
Runs AS (
    SELECT
        s.MachineID,
        s.MachineName,
        s.StartTime,
        ROW_NUMBER() OVER (PARTITION BY s.MachineID ORDER BY s.StartTime) AS RunNumber,
        LEAD(s.StartTime) OVER (PARTITION BY s.MachineID ORDER BY s.StartTime) AS NextStartTime
    FROM Starts s
)
SELECT
    r.MachineID                                  AS ResourceID,
    r.MachineName                                AS ComputerName,

    adv.PackageID                                AS TSID,
    COALESCE(tsp.Name, p.Name)                   AS TSName,

    r.RunNumber,
    r.StartTime                                  AS TSStartTime,                                    -- UTC technique
    CAST((r.StartTime AT TIME ZONE 'UTC' AT TIME ZONE @ParisTZ) AS datetime2(0)) AS TSStartTimeLocal,

    Eval.EffectiveEndTime                        AS TSEndTime,                                      -- UTC technique
    CASE WHEN Eval.EffectiveEndTime IS NOT NULL
         THEN CAST((Eval.EffectiveEndTime AT TIME ZONE 'UTC' AT TIME ZONE @ParisTZ) AS datetime2(0))
    END                                          AS TSEndTimeLocal,

    CASE
        WHEN Eval.EndReason = 11171 THEN 'Success'
        WHEN Eval.EndReason = 11170 THEN 'Error'
        WHEN Eval.EndReason IN (-1, -2) THEN 'Canceled'   -- -1 relaunch, -2 timeout
        ELSE 'In Progress'
    END                                          AS RunStatus,

    -- Progress (%) uniquement si InProgress
    CASE
        WHEN Eval.EndReason IS NULL AND TSDef.TSMaxStep > 0
            THEN CAST(100.0 * ISNULL(LastStep.LastStepNo, 0) / TSDef.TSMaxStep AS DECIMAL(5,2))
        ELSE NULL
    END                                          AS ProgressPercent,

    -- Nom de la step en cours (InProgress)
    CASE
        WHEN Eval.EndReason IS NULL
            THEN COALESCE(Pretty.CurrStepName, Pretty.LastAnyName)
        ELSE NULL
    END                                          AS CurrentStepName,

    -- Stop step (n�) pour Error/Cancel
    CASE
        WHEN Eval.EndReason = 11170 THEN COALESCE(NULLIF(TRY_CONVERT(int, EndEvt.EndStepNo), 0), LastStep.LastStepNo)
        WHEN Eval.EndReason IN (-1, -2) THEN LastStep.LastStepNo
        ELSE NULL
    END                                          AS StopStepNumber,

    -- Stop step (nom) pour Error/Cancel
    CASE
        WHEN Eval.EndReason = 11170 THEN COALESCE(Pretty.EndEvtName, Pretty.LastAnyName, Pretty.LastStepName)
        WHEN Eval.EndReason IN (-1, -2) THEN COALESCE(Pretty.LastStepName, Pretty.LastAnyName)
        ELSE NULL
    END                                          AS StopStepName,

    -- D�tails d�erreur (11170)
    CASE WHEN Eval.EndReason = 11170 THEN EndEvt.EndErrorText END AS ErrorMessage,
    CASE WHEN Eval.EndReason = 11170 THEN EndEvt.EndWin32Error END AS ErrorCode,

    -- ActionOutput utile (erreur/cancel) � on prend un texte � parlant � si dispo
    COALESCE(EndEvt.EndLongText, AnyName.LastAnyText, LastStep.LastStepText) AS LastActionOutput,

    DATEDIFF(SECOND, r.StartTime, COALESCE(Eval.EffectiveEndTime, @NowUTC))  AS DurationSeconds,
    CONVERT(char(8),
        DATEADD(SECOND, DATEDIFF(SECOND, r.StartTime, COALESCE(Eval.EffectiveEndTime, @NowUTC)), 0), 108
    )                                            AS DurationHHMMSS,

    Steps.UniqueSteps                            AS StepsPlayedDistinct,

    -- Pour info/debug: AdvID d�tect�
    AdvPick.AdvertID                             AS AdvertisementID

FROM Runs r

-- ====== IDENTIFICATION DU DEPLOIEMENT (AdvertID depuis les textes) ======
OUTER APPLY (
    -- On cherche "AdvertID='XXXXXXX'" dans InsStrValue10..2 dans la fen�tre du run
    SELECT TOP (1)
        AdvertID =
            SUBSTRING(v.txt, pos + LEN('AdvertID='''), CHARINDEX('''', v.txt, pos + LEN('AdvertID=''')) - (pos + LEN('AdvertID=''')))
    FROM Src s
    CROSS APPLY (VALUES (s.InsStrValue10),(s.InsStrValue9),(s.InsStrValue8),(s.InsStrValue7),(s.InsStrValue6),(s.InsStrValue5),(s.InsStrValue4),(s.InsStrValue3),(s.InsStrValue2)) t(txt)
    CROSS APPLY (SELECT CHARINDEX('AdvertID=''', t.txt)) AS f(pos)
    CROSS APPLY (SELECT t.txt) AS v(txt)
    WHERE s.MachineID = r.MachineID
      AND s.[Time]   >= r.StartTime
      AND (r.NextStartTime IS NULL OR s.[Time] < r.NextStartTime)
      AND t.txt IS NOT NULL
      AND f.pos > 0
    ORDER BY s.[Time] ASC
) AdvPick

LEFT JOIN v_Advertisement       AS adv ON adv.AdvertisementID = AdvPick.AdvertID
LEFT JOIN v_TaskSequencePackage AS tsp ON tsp.PackageID       = adv.PackageID
LEFT JOIN v_Package             AS p   ON p.PackageID         = adv.PackageID

-- ====== FIN DE RUN (11170 / 11171) ======
OUTER APPLY (
    SELECT TOP (1)
        e.[Time]                    AS EndTime,
        e.MessageID                 AS EndMsgID,
        e.Win32Error                AS EndWin32Error,
        e.InsStrValue1              AS EndStepNo,
        e.InsStrValue2              AS EndActionName,
        e.InsStrValue3              AS EndGroupName,
        -- Texte d�erreur/d�taill�: on prend le champ le plus fourni
        COALESCE(NULLIF(LTRIM(RTRIM(e.InsStrValue9)),''), NULLIF(LTRIM(RTRIM(e.InsStrValue8)),''), NULLIF(LTRIM(RTRIM(e.InsStrValue7)),''), NULLIF(LTRIM(RTRIM(e.InsStrValue6)),''), NULLIF(LTRIM(RTRIM(e.InsStrValue5)),''), NULLIF(LTRIM(RTRIM(e.InsStrValue4)),''), NULLIF(LTRIM(RTRIM(e.InsStrValue3)),''), NULLIF(LTRIM(RTRIM(e.InsStrValue2)),''), NULLIF(LTRIM(RTRIM(e.InsStrValue1)),'')) AS EndLongText,
        -- Message � court � (si dispo)
        COALESCE(NULLIF(LTRIM(RTRIM(e.InsStrValue2)),''), NULLIF(LTRIM(RTRIM(e.InsStrValue3)),'')) AS EndErrorText
    FROM Src e
    WHERE e.MachineID = r.MachineID
      AND e.[Time]   >= r.StartTime
      AND (r.NextStartTime IS NULL OR e.[Time] < r.NextStartTime)
      AND e.MessageID IN (11170, 11171)
    ORDER BY e.[Time] ASC
) EndEvt

-- ====== CALCUL FIN EFFECTIVE / RAISON ======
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
              WHEN EndEvt.EndTime IS NOT NULL THEN EndEvt.EndMsgID     -- 11171 / 11170
              WHEN r.NextStartTime IS NOT NULL THEN -1                 -- canceled (relaunch)
              WHEN DATEDIFF(HOUR, r.StartTime, @NowUTC) >= @MaxHours THEN -2  -- canceled (timeout)
              ELSE NULL
            END
) Eval

-- ====== DERNIER STEP (>0) ATTEINT DANS LA FEN�TRE ======
OUTER APPLY (
    SELECT TOP (1)
        s.StepNo        AS LastStepNo,
        s.InsStrValue2  AS LastActionName,
        s.InsStrValue3  AS LastGroupName,
        COALESCE(NULLIF(LTRIM(RTRIM(s.InsStrValue9)),''), NULLIF(LTRIM(RTRIM(s.InsStrValue8)),''), NULLIF(LTRIM(RTRIM(s.InsStrValue7)),''), NULLIF(LTRIM(RTRIM(s.InsStrValue6)),''), NULLIF(LTRIM(RTRIM(s.InsStrValue5)),''), NULLIF(LTRIM(RTRIM(s.InsStrValue4)),'')) AS LastStepText
    FROM Src s
    WHERE s.MachineID = r.MachineID
      AND s.StepNo    > 0
      AND s.[Time]   >= r.StartTime
      AND s.[Time]   <= COALESCE(Eval.EffectiveEndTime, @NowUTC)
    ORDER BY s.[Time] DESC, s.StepNo DESC
) LastStep

-- ====== DERNIER ENREG. AVEC ActionName NON VIDE (fallback libell�) ======
OUTER APPLY (
    SELECT TOP (1)
        NULLIF(LTRIM(RTRIM(s.InsStrValue2)), '') AS LastAnyName,
        COALESCE(NULLIF(LTRIM(RTRIM(s.InsStrValue9)),''), NULLIF(LTRIM(RTRIM(s.InsStrValue8)),''), NULLIF(LTRIM(RTRIM(s.InsStrValue7)),''), NULLIF(LTRIM(RTRIM(s.InsStrValue6)),''), NULLIF(LTRIM(RTRIM(s.InsStrValue5)),''), NULLIF(LTRIM(RTRIM(s.InsStrValue4)),'')) AS LastAnyText
    FROM Src s
    WHERE s.MachineID = r.MachineID
      AND s.[Time]   >= r.StartTime
      AND s.[Time]   <= COALESCE(Eval.EffectiveEndTime, @NowUTC)
      AND NULLIF(LTRIM(RTRIM(s.InsStrValue2)), '') IS NOT NULL
    ORDER BY s.[Time] DESC
) AnyName

-- ====== NOMMAGE LISIBLES (erreur / step / courant) ======
CROSS APPLY (
    SELECT
        EndEvtName =
            CASE
              WHEN NULLIF(LTRIM(RTRIM(EndEvt.EndActionName)), '') IS NOT NULL
                   AND NULLIF(LTRIM(RTRIM(EndEvt.EndGroupName)), '')  IS NOT NULL
                THEN LTRIM(RTRIM(EndEvt.EndActionName)) + N' (groupe: ' + LTRIM(RTRIM(EndEvt.EndGroupName)) + N')'
              ELSE COALESCE(
                       NULLIF(LTRIM(RTRIM(EndEvt.EndActionName)), ''),
                       NULLIF(LTRIM(RTRIM(EndEvt.EndGroupName)), '')
                   )
            END,
        LastStepName =
            CASE
              WHEN NULLIF(LTRIM(RTRIM(LastStep.LastActionName)), '') IS NOT NULL
                   AND NULLIF(LTRIM(RTRIM(LastStep.LastGroupName)), '')  IS NOT NULL
                THEN LTRIM(RTRIM(LastStep.LastActionName)) + N' (groupe: ' + LTRIM(RTRIM(LastStep.LastGroupName)) + N')'
              ELSE COALESCE(
                       NULLIF(LTRIM(RTRIM(LastStep.LastActionName)), ''),
                       NULLIF(LTRIM(RTRIM(LastStep.LastGroupName)), '')
                   )
            END,
        CurrStepName =
            CASE
              WHEN NULLIF(LTRIM(RTRIM(LastStep.LastActionName)), '') IS NOT NULL
                   AND NULLIF(LTRIM(RTRIM(LastStep.LastGroupName)), '')  IS NOT NULL
                THEN LTRIM(RTRIM(LastStep.LastActionName)) + N' (groupe: ' + LTRIM(RTRIM(LastStep.LastGroupName)) + N')'
              ELSE COALESCE(
                       NULLIF(LTRIM(RTRIM(LastStep.LastActionName)), ''),
                       NULLIF(LTRIM(RTRIM(LastStep.LastGroupName)), '')
                   )
            END,
        LastAnyName = AnyName.LastAnyName
) Pretty

-- ====== NOMBRE D��TAPES DISTINCTES (>0) ======
OUTER APPLY (
    SELECT COUNT(DISTINCT s.StepNo) AS UniqueSteps
    FROM Src s
    WHERE s.MachineID = r.MachineID
      AND s.StepNo    > 0
      AND s.[Time]   >= r.StartTime
      AND (
            (Eval.EffectiveEndTime IS NOT NULL AND s.[Time] <= Eval.EffectiveEndTime)
         OR (Eval.EffectiveEndTime IS NULL AND (r.NextStartTime IS NULL OR s.[Time] < r.NextStartTime))
      )
) Steps

-- ====== MAX STEP DE LA TS (pour Progress%) ======
CROSS APPLY (
    SELECT TSMaxStep =
        COALESCE(
            -- Max step observ� sur ce d�ploiement (AdvertID) dans les logs
            (SELECT MAX(TRY_CONVERT(int, s2.InsStrValue1))
             FROM Src s2
             CROSS APPLY (VALUES (s2.InsStrValue10),(s2.InsStrValue9),(s2.InsStrValue8),(s2.InsStrValue7),(s2.InsStrValue6),(s2.InsStrValue5),(s2.InsStrValue4),(s2.InsStrValue3),(s2.InsStrValue2)) v(txt)
             WHERE AdvPick.AdvertID IS NOT NULL
               AND v.txt IS NOT NULL
               AND CHARINDEX('AdvertID=''' + AdvPick.AdvertID + '''', v.txt) > 0
               AND TRY_CONVERT(int, s2.InsStrValue1) > 0),
            -- Repli: max step vu sur CE run
            ISNULL(LastStep.LastStepNo, 0)
        )
) TSDef

WHERE r.StartTime >= @SinceUTC
ORDER BY r.StartTime DESC, r.MachineName, TSName, r.RunNumber;
