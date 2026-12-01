/*------------------------------------------------------------------------
    File        : ABLRooms.p
    Purpose     : Backrooms-style first-person explorer.
                  Game logic (level generation, movement, collisions,
                  exit detection, HUD) is ABL.
                  Rendering is done by the .NET assembly ABLRooms.dll (bin/). 
    Author(s)   : Carlos Vega
    Created     : 01/12/2026
    Notes       : W/S or Up/Down = move, A/D = strafe, Left/Right = turn,
                  Shift = run, M = map, Esc = quit.
  ----------------------------------------------------------------------*/
BLOCK-LEVEL ON ERROR UNDO, THROW.

&SCOPED-DEFINE MAP-W  48
&SCOPED-DEFINE MAP-H  48
&SCOPED-DEFINE ROOM   6
&SCOPED-DEFINE RADIUS 0.22

/* Windows virtual key codes */
&SCOPED-DEFINE K-SHIFT 16
&SCOPED-DEFINE K-ESC   27
&SCOPED-DEFINE K-LEFT  37
&SCOPED-DEFINE K-UP    38
&SCOPED-DEFINE K-RIGHT 39
&SCOPED-DEFINE K-DOWN  40
&SCOPED-DEFINE K-A     65
&SCOPED-DEFINE K-D     68
&SCOPED-DEFINE K-M     77
&SCOPED-DEFINE K-S     83
&SCOPED-DEFINE K-W     87

DEFINE VARIABLE oForm        AS ABLRooms.GameForm          NO-UNDO.
DEFINE VARIABLE oTimer       AS System.Windows.Forms.Timer NO-UNDO.
DEFINE VARIABLE cMap         AS CHARACTER NO-UNDO.
DEFINE VARIABLE dPosX        AS DECIMAL   NO-UNDO.
DEFINE VARIABLE dPosY        AS DECIMAL   NO-UNDO.
DEFINE VARIABLE dAngle       AS DECIMAL   NO-UNDO.
DEFINE VARIABLE dWalk        AS DECIMAL   NO-UNDO.
DEFINE VARIABLE dBob         AS DECIMAL   NO-UNDO.
DEFINE VARIABLE iExitX       AS INTEGER   NO-UNDO.
DEFINE VARIABLE iExitY       AS INTEGER   NO-UNDO.
DEFINE VARIABLE iLevel       AS INTEGER   NO-UNDO INITIAL -1.
DEFINE VARIABLE iLastMs      AS INT64     NO-UNDO.
DEFINE VARIABLE iLevelMs     AS INT64     NO-UNDO.
DEFINE VARIABLE lShowMap     AS LOGICAL   NO-UNDO.
DEFINE VARIABLE cBanner      AS CHARACTER NO-UNDO.
DEFINE VARIABLE lSeen        AS LOGICAL   NO-UNDO.
DEFINE VARIABLE iFrames      AS INTEGER   NO-UNDO.
DEFINE VARIABLE iFps         AS INTEGER   NO-UNDO.
DEFINE VARIABLE iFpsMs       AS INT64     NO-UNDO.

/* Entities roaming the level */
DEFINE TEMP-TABLE ttEnt NO-UNDO
    FIELD dX     AS DECIMAL
    FIELD dY     AS DECIMAL
    FIELD dAng   AS DECIMAL
    FIELD dPhase AS DECIMAL
    FIELD lChase AS LOGICAL.

/* ---------------------------------------------------------------- */
FUNCTION CellAt RETURNS CHARACTER (piX AS INTEGER, piY AS INTEGER):
    IF piX < 0 OR piY < 0 OR piX >= {&MAP-W} OR piY >= {&MAP-H} THEN
        RETURN "#".
    RETURN SUBSTRING(cMap, piY * {&MAP-W} + piX + 1, 1).
END FUNCTION.

/* Player bounding box overlaps any non-floor cell? */
FUNCTION IsBlocked RETURNS LOGICAL (pdX AS DECIMAL, pdY AS DECIMAL):
    DEFINE VARIABLE iX1 AS INTEGER NO-UNDO.
    DEFINE VARIABLE iX2 AS INTEGER NO-UNDO.
    DEFINE VARIABLE iY1 AS INTEGER NO-UNDO.
    DEFINE VARIABLE iY2 AS INTEGER NO-UNDO.

    ASSIGN
        iX1 = TRUNCATE(pdX - {&RADIUS}, 0)
        iX2 = TRUNCATE(pdX + {&RADIUS}, 0)
        iY1 = TRUNCATE(pdY - {&RADIUS}, 0)
        iY2 = TRUNCATE(pdY + {&RADIUS}, 0).

    RETURN CellAt(iX1, iY1) <> "." OR CellAt(iX2, iY1) <> "."
        OR CellAt(iX1, iY2) <> "." OR CellAt(iX2, iY2) <> ".".
END FUNCTION.

/* Walks a straight line in 0.25-cell steps; FALSE if any wall is hit */
FUNCTION HasLineOfSight RETURNS LOGICAL
    (pdX1 AS DECIMAL, pdY1 AS DECIMAL, pdX2 AS DECIMAL, pdY2 AS DECIMAL):
    DEFINE VARIABLE iSteps AS INTEGER NO-UNDO.
    DEFINE VARIABLE iI     AS INTEGER NO-UNDO.
    DEFINE VARIABLE dT     AS DECIMAL NO-UNDO.

    iSteps = INTEGER(TRUNCATE(SQRT((pdX2 - pdX1) * (pdX2 - pdX1)
                                 + (pdY2 - pdY1) * (pdY2 - pdY1)) / 0.25, 0)) + 1.
    DO iI = 1 TO iSteps:
        dT = iI / iSteps.
        IF CellAt(INTEGER(TRUNCATE(pdX1 + (pdX2 - pdX1) * dT, 0)),
                  INTEGER(TRUNCATE(pdY1 + (pdY2 - pdY1) * dT, 0))) <> "." THEN
            RETURN FALSE.
    END.
    RETURN TRUE.
END FUNCTION.

FUNCTION Clock RETURNS CHARACTER (piMs AS INT64):
    DEFINE VARIABLE iSec AS INTEGER NO-UNDO.
    iSec = INTEGER(TRUNCATE(piMs / 1000, 0)).
    RETURN STRING(TRUNCATE(iSec / 60, 0), "99") + ":" + STRING(iSec MOD 60, "99").
END FUNCTION.

/* ---------------------------------------------------------------- */
PROCEDURE SetCell:
    DEFINE INPUT PARAMETER piX AS INTEGER   NO-UNDO.
    DEFINE INPUT PARAMETER piY AS INTEGER   NO-UNDO.
    DEFINE INPUT PARAMETER pcC AS CHARACTER NO-UNDO.

    IF piX >= 0 AND piY >= 0 AND piX < {&MAP-W} AND piY < {&MAP-H} THEN
        OVERLAY(cMap, piY * {&MAP-W} + piX + 1, 1) = pcC.
END PROCEDURE.

/* Grid of rooms; every internal wall keeps a 2-cell doorway, so the
   whole level stays connected. */
PROCEDURE GenerateLevel:
    DEFINE VARIABLE iX   AS INTEGER NO-UNDO.
    DEFINE VARIABLE iY   AS INTEGER NO-UNDO.
    DEFINE VARIABLE iK   AS INTEGER NO-UNDO.
    DEFINE VARIABLE iGap AS INTEGER NO-UNDO.

    cMap = FILL(".", {&MAP-W} * {&MAP-H}).

    DO iY = 0 TO {&MAP-H} - 1 BY {&ROOM}:
        DO iX = 0 TO {&MAP-W} - 1 BY {&ROOM}:
            IF RANDOM(1, 100) <= 60 THEN DO:
                iGap = RANDOM(1, {&ROOM} - 2).
                DO iK = 0 TO {&ROOM} - 1:
                    IF iK < iGap OR iK > iGap + 1 THEN RUN SetCell(iX + iK, iY, "#").
                END.
            END.
            IF RANDOM(1, 100) <= 60 THEN DO:
                iGap = RANDOM(1, {&ROOM} - 2).
                DO iK = 0 TO {&ROOM} - 1:
                    IF iK < iGap OR iK > iGap + 1 THEN RUN SetCell(iX, iY + iK, "#").
                END.
            END.
            IF RANDOM(1, 100) <= 35 THEN
                RUN SetCell(iX + 3, iY + 3, "P").
        END.
    END.

    /* outer walls */
    DO iK = 0 TO {&MAP-W} - 1:
        RUN SetCell(iK, 0, "#").
        RUN SetCell(iK, {&MAP-H} - 1, "#").
    END.
    DO iK = 0 TO {&MAP-H} - 1:
        RUN SetCell(0, iK, "#").
        RUN SetCell({&MAP-W} - 1, iK, "#").
    END.

    /* clear spawn area */
    RUN SetCell(1, 1, ".").
    RUN SetCell(2, 1, ".").
    RUN SetCell(1, 2, ".").
    RUN SetCell(2, 2, ".").

    /* exit door on the far east wall, never on a room edge row */
    REPEAT:
        iExitY = RANDOM(INTEGER({&MAP-H} / 2), {&MAP-H} - 3).
        IF iExitY MOD {&ROOM} <> 0 THEN LEAVE.
    END.
    iExitX = {&MAP-W} - 1.
    RUN SetCell(iExitX, iExitY, "E").
    RUN SetCell(iExitX - 1, iExitY, ".").
    RUN SetCell(iExitX - 2, iExitY, ".").
END PROCEDURE.

/* Entities spawn on free cells at least 12 cells away from the player */
PROCEDURE SpawnEntities:
    DEFINE VARIABLE iNum AS INTEGER NO-UNDO.
    DEFINE VARIABLE iX AS INTEGER NO-UNDO.
    DEFINE VARIABLE iY AS INTEGER NO-UNDO.

    EMPTY TEMP-TABLE ttEnt.
    DO iNum = 1 TO MINIMUM(3 + iLevel, 10):
        REPEAT:
            ASSIGN
                iX = RANDOM(1, {&MAP-W} - 2)
                iY = RANDOM(1, {&MAP-H} - 2).
            IF CellAt(iX, iY) = "." AND (iX - 1) * (iX - 1) + (iY - 1) * (iY - 1) > 144 THEN
                LEAVE.
        END.
        CREATE ttEnt.
        ASSIGN
            ttEnt.dX   = iX + 0.5
            ttEnt.dY   = iY + 0.5
            ttEnt.dAng = RANDOM(0, 628) / 100.
    END.
END PROCEDURE.

/* Wander randomly; chase when the player is within sight */
PROCEDURE UpdateEntities:
    DEFINE INPUT  PARAMETER pdDt    AS DECIMAL NO-UNDO.
    DEFINE OUTPUT PARAMETER plCaught AS LOGICAL NO-UNDO.

    DEFINE VARIABLE dDx    AS DECIMAL NO-UNDO.
    DEFINE VARIABLE dDy    AS DECIMAL NO-UNDO.
    DEFINE VARIABLE dDist  AS DECIMAL NO-UNDO.
    DEFINE VARIABLE dSpd   AS DECIMAL NO-UNDO.
    DEFINE VARIABLE dMx    AS DECIMAL NO-UNDO.
    DEFINE VARIABLE dMy    AS DECIMAL NO-UNDO.
    DEFINE VARIABLE lMoved AS LOGICAL NO-UNDO.

    lSeen = FALSE.
    oForm:ClearSprites().

    FOR EACH ttEnt:
        ASSIGN
            dDx   = dPosX - ttEnt.dX
            dDy   = dPosY - ttEnt.dY
            dDist = SQRT(dDx * dDx + dDy * dDy)
            ttEnt.lChase = dDist < 9 AND HasLineOfSight(ttEnt.dX, ttEnt.dY, dPosX, dPosY).

        IF ttEnt.lChase THEN
            ASSIGN
                lSeen      = TRUE
                ttEnt.dAng = System.Math:Atan2(dDy, dDx)
                dSpd       = 2.0 * pdDt.   /* walk 2.4, run 4.2: you can escape */
        ELSE DO:
            dSpd = 0.9 * pdDt.
            IF RANDOM(1, 100) <= 2 THEN
                ttEnt.dAng = ttEnt.dAng + (RANDOM(0, 200) - 100) / 100.
        END.

        ASSIGN
            dMx    = System.Math:Cos(ttEnt.dAng) * dSpd
            dMy    = System.Math:Sin(ttEnt.dAng) * dSpd
            lMoved = FALSE.
        IF NOT IsBlocked(ttEnt.dX + dMx, ttEnt.dY) THEN
            ASSIGN ttEnt.dX = ttEnt.dX + dMx  lMoved = TRUE.
        IF NOT IsBlocked(ttEnt.dX, ttEnt.dY + dMy) THEN
            ASSIGN ttEnt.dY = ttEnt.dY + dMy  lMoved = TRUE.
        IF NOT lMoved AND NOT ttEnt.lChase THEN
            ttEnt.dAng = RANDOM(0, 628) / 100.

        ttEnt.dPhase = ttEnt.dPhase + dSpd * 5.
        IF dDist < 0.45 THEN plCaught = TRUE.

        oForm:AddSprite(ttEnt.dX, ttEnt.dY, 0, INTEGER(TRUNCATE(ttEnt.dPhase, 0)) MOD 2).
    END.
END PROCEDURE.

PROCEDURE StartLevel:
    RUN GenerateLevel.
    oForm:SetMap({&MAP-W}, {&MAP-H}, cMap).
    ASSIGN
        dPosX    = 1.5
        dPosY    = 1.5
        dAngle   = 0.785
        dWalk    = 0
        iLevelMs = ETIME.
    RUN SpawnEntities.
END PROCEDURE.

PROCEDURE NewLevel:
    iLevel  = iLevel + 1.
    cBanner = "LEVEL " + STRING(iLevel) + "~nFind the exit".
    RUN StartLevel.
END PROCEDURE.

/* ---------------------------------------------------------------- */
PROCEDURE OnTick:
    DEFINE INPUT PARAMETER sender AS System.Object    NO-UNDO.
    DEFINE INPUT PARAMETER e      AS System.EventArgs NO-UNDO.

    DEFINE VARIABLE iNow    AS INT64   NO-UNDO.
    DEFINE VARIABLE iElapse AS INT64   NO-UNDO.
    DEFINE VARIABLE dDt     AS DECIMAL NO-UNDO.
    DEFINE VARIABLE dSpeed  AS DECIMAL NO-UNDO.
    DEFINE VARIABLE dCos    AS DECIMAL NO-UNDO.
    DEFINE VARIABLE dSin    AS DECIMAL NO-UNDO.
    DEFINE VARIABLE dFwd    AS DECIMAL NO-UNDO.
    DEFINE VARIABLE dSide   AS DECIMAL NO-UNDO.
    DEFINE VARIABLE dMoveX  AS DECIMAL NO-UNDO.
    DEFINE VARIABLE dMoveY  AS DECIMAL NO-UNDO.
    DEFINE VARIABLE iAlpha  AS INTEGER NO-UNDO.
    DEFINE VARIABLE lCaught AS LOGICAL NO-UNDO.

    ASSIGN
        iNow    = ETIME
        dDt     = (iNow - iLastMs) / 1000
        iLastMs = iNow.
    IF dDt > 0.1 THEN dDt = 0.1.

    /* frames per second, refreshed once a second */
    iFrames = iFrames + 1.
    IF iNow - iFpsMs >= 1000 THEN
        ASSIGN
            iFps    = INTEGER(iFrames * 1000 / (iNow - iFpsMs))
            iFrames = 0
            iFpsMs  = iNow.

    IF oForm:WasPressed({&K-ESC}) THEN DO:
        oTimer:Stop().
        oForm:Close().
        RETURN.
    END.
    IF oForm:WasPressed({&K-M}) THEN lShowMap = NOT lShowMap.

    /* turning */
    IF oForm:IsDown({&K-LEFT})  THEN dAngle = dAngle - 2.4 * dDt.
    IF oForm:IsDown({&K-RIGHT}) THEN dAngle = dAngle + 2.4 * dDt.

    /* movement intent */
    IF oForm:IsDown({&K-W}) OR oForm:IsDown({&K-UP})   THEN dFwd = dFwd + 1.
    IF oForm:IsDown({&K-S}) OR oForm:IsDown({&K-DOWN}) THEN dFwd = dFwd - 1.
    IF oForm:IsDown({&K-D}) THEN dSide = dSide + 1.
    IF oForm:IsDown({&K-A}) THEN dSide = dSide - 1.

    dSpeed = (IF oForm:IsDown({&K-SHIFT}) THEN 4.2 ELSE 2.4) * dDt.
    IF dFwd <> 0 AND dSide <> 0 THEN dSpeed = dSpeed * 0.7071.

    ASSIGN
        dCos   = System.Math:Cos(dAngle)
        dSin   = System.Math:Sin(dAngle)
        dMoveX = (dCos * dFwd - dSin * dSide) * dSpeed
        dMoveY = (dSin * dFwd + dCos * dSide) * dSpeed.

    /* axis-separated collision = wall sliding */
    IF dMoveX <> 0 AND NOT IsBlocked(dPosX + dMoveX, dPosY) THEN dPosX = dPosX + dMoveX.
    IF dMoveY <> 0 AND NOT IsBlocked(dPosX, dPosY + dMoveY) THEN dPosY = dPosY + dMoveY.

    /* head bob */
    IF dFwd <> 0 OR dSide <> 0 THEN
        ASSIGN
            dWalk = dWalk + dSpeed * 4.5
            dBob  = System.Math:Sin(dWalk) * 3.
    ELSE
        dBob = dBob * 0.85.

    /* reached the exit? */
    IF (dPosX - (iExitX + 0.5)) * (dPosX - (iExitX + 0.5))
     + (dPosY - (iExitY + 0.5)) * (dPosY - (iExitY + 0.5)) < 1.3 THEN
        RUN NewLevel.

    /* entities: move, collect sprites, check contact */
    RUN UpdateEntities(dDt, OUTPUT lCaught).
    IF lCaught THEN DO:
        cBanner = "CAUGHT~nLEVEL " + STRING(iLevel) + " restarts".
        RUN StartLevel.
        RUN UpdateEntities(0, OUTPUT lCaught).
    END.

    /* HUD + banner */
    iElapse = ETIME - iLevelMs.
    oForm:SetHud("ABLRooms   LEVEL " + STRING(iLevel) + "   " + Clock(iElapse)
               + "   FPS " + STRING(iFps)
               + "   [M] map  [Esc] quit"
               + (IF lSeen THEN "~n>> SOMETHING SEES YOU <<" ELSE "")).
    iAlpha = IF iElapse < 1500 THEN 255
             ELSE IF iElapse < 2500 THEN INTEGER(255 - (iElapse - 1500) * 255 / 1000)
             ELSE 0.
    oForm:SetBanner(cBanner, iAlpha).

    oForm:ShowMap = lShowMap.
    oForm:RenderFrame(dPosX, dPosY, dAngle, dBob).
END PROCEDURE.

/* ------------------------------ main ---------------------------- */
DEFINE VARIABLE iSeed AS INTEGER NO-UNDO.
DEFINE VARIABLE iJunk AS INTEGER NO-UNDO.

/* RANDOM is repeatable per session without -rand 2; burn a time-based amount */
DO iSeed = 1 TO TIME MOD 997 + MTIME MOD 113:
    iJunk = RANDOM(1, 2).
END.

oForm = NEW ABLRooms.GameForm().
RUN NewLevel.

oTimer = NEW System.Windows.Forms.Timer().
oTimer:Interval = 15.
oTimer:Tick:Subscribe("OnTick").
iLastMs = ETIME.
oTimer:Start().

WAIT-FOR System.Windows.Forms.Application:Run(oForm).

oTimer:Stop().
DELETE OBJECT oTimer NO-ERROR.
DELETE OBJECT oForm NO-ERROR.
QUIT.
