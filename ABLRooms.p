/*------------------------------------------------------------------------
    File        : ABLRooms.p
    Purpose     : Backrooms-style first-person explorer.
                  Game logic (level generation, movement, collisions,
                  exit detection, HUD) is ABL.
                  Rendering is done by the .NET assembly ABLRooms.dll (bin/).
                  Sprites are ASCII pixel art and textures are painted
                  procedurally, both here, and sent to the engine at
                  startup (LoadArt).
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

/* Pixel art: size (symbols per side), sprite kinds, texture slots */
&SCOPED-DEFINE ART-SIZE    64
&SCOPED-DEFINE SPR-ENTITY  0
&SCOPED-DEFINE TEX-WALL    0
&SCOPED-DEFINE TEX-PILLAR  1
&SCOPED-DEFINE TEX-EXIT    2
&SCOPED-DEFINE TEX-FLOOR   3
&SCOPED-DEFINE TEX-CEILING 4
&SCOPED-DEFINE TEX-LIGHT   5
&SCOPED-DEFINE TEX-PIXELS  4096  /* ART-SIZE * ART-SIZE */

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

        oForm:AddSprite(ttEnt.dX, ttEnt.dY, {&SPR-ENTITY}, INTEGER(TRUNCATE(ttEnt.dPhase, 0)) MOD 2).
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

/* ----------------------------- art ------------------------------ */
/* Sprites are ASCII pixel art: one symbol per pixel,
   {&ART-SIZE} x {&ART-SIZE}, row by row. Symbols map to colours in DefinePalette;
   "." (or any symbol not in the palette) is transparent. */

/* Symbol, RGB, noise (random +/- per pixel), glow (ignores fog) */
PROCEDURE DefinePalette:
    oForm:SetPaletteColor("#",  13,  19,  12,  3, FALSE). /* entity body */
    oForm:SetPaletteColor("o", 156, 255, 110,  0, TRUE ). /* entity eyes (emissive) */
END PROCEDURE.

PROCEDURE LoadArt:
    RUN DefinePalette.
    RUN LoadEntityFrame0.
    RUN LoadEntityFrame1.
    RUN LoadTextures.
END PROCEDURE.

/* Entity, frame 0: legs together, arms level */
PROCEDURE LoadEntityFrame0:
    DEFINE VARIABLE cPix AS CHARACTER NO-UNDO.

    cPix = cPix + "................................................................".
    cPix = cPix + "................................................................".
    cPix = cPix + "................................................................".
    cPix = cPix + ".............................######.............................".
    cPix = cPix + "...........................##########...........................".
    cPix = cPix + "...........................##########...........................".
    cPix = cPix + "..........................############..........................".
    cPix = cPix + "..........................############..........................".
    cPix = cPix + "..........................############..........................".
    cPix = cPix + "..........................##oo####oo##..........................".
    cPix = cPix + "..........................##oo####oo##..........................".
    cPix = cPix + "..........................############..........................".
    cPix = cPix + "...........................##########...........................".
    cPix = cPix + "...........................##########...........................".
    cPix = cPix + ".............................######.............................".
    cPix = cPix + ".............................######.............................".
    cPix = cPix + ".............................######.............................".
    cPix = cPix + ".............................######.............................".
    cPix = cPix + "........................################........................".
    cPix = cPix + "....................########################....................".
    cPix = cPix + "....................########################....................".
    cPix = cPix + "....................########################....................".
    cPix = cPix + "....................########################....................".
    cPix = cPix + "....................########################....................".
    cPix = cPix + "....................########################....................".
    cPix = cPix + "....................########################....................".
    cPix = cPix + "....................########################....................".
    cPix = cPix + "....................########################....................".
    cPix = cPix + "....................########################....................".
    cPix = cPix + "....................########################....................".
    cPix = cPix + "....................########################....................".
    cPix = cPix + "....................########################....................".
    cPix = cPix + "....................########################....................".
    cPix = cPix + "....................########################....................".
    cPix = cPix + "....................########################....................".
    cPix = cPix + "....................########################....................".
    cPix = cPix + "....................########################....................".
    cPix = cPix + "....................########################....................".
    cPix = cPix + "....................########################....................".
    cPix = cPix + "....................########################....................".
    cPix = cPix + "....................########################....................".
    cPix = cPix + "....................########################....................".
    cPix = cPix + "....................########################....................".
    cPix = cPix + "....................####.######..######.####....................".
    cPix = cPix + "....................####.######..######.####....................".
    cPix = cPix + ".........................######..######.........................".
    cPix = cPix + ".........................######..######.........................".
    cPix = cPix + ".........................######..######.........................".
    cPix = cPix + ".........................######..######.........................".
    cPix = cPix + ".........................######..######.........................".
    cPix = cPix + ".........................######..######.........................".
    cPix = cPix + ".........................######..######.........................".
    cPix = cPix + ".........................######..######.........................".
    cPix = cPix + ".........................######..######.........................".
    cPix = cPix + ".........................######..######.........................".
    cPix = cPix + ".........................######..######.........................".
    cPix = cPix + ".........................######..######.........................".
    cPix = cPix + ".........................######..######.........................".
    cPix = cPix + ".........................######..######.........................".
    cPix = cPix + ".........................######..######.........................".
    cPix = cPix + ".........................######..######.........................".
    cPix = cPix + ".........................######..######.........................".
    cPix = cPix + ".........................######..######.........................".
    cPix = cPix + ".........................######..######.........................".

    oForm:LoadSprite({&SPR-ENTITY}, 0, {&ART-SIZE}, {&ART-SIZE}, cPix).
END PROCEDURE.

/* Entity, frame 1: mid-stride, arms swinging */
PROCEDURE LoadEntityFrame1:
    DEFINE VARIABLE cPix AS CHARACTER NO-UNDO.

    cPix = cPix + "................................................................".
    cPix = cPix + "................................................................".
    cPix = cPix + "................................................................".
    cPix = cPix + ".............................######.............................".
    cPix = cPix + "...........................##########...........................".
    cPix = cPix + "...........................##########...........................".
    cPix = cPix + "..........................############..........................".
    cPix = cPix + "..........................############..........................".
    cPix = cPix + "..........................############..........................".
    cPix = cPix + "..........................##oo####oo##..........................".
    cPix = cPix + "..........................##oo####oo##..........................".
    cPix = cPix + "..........................############..........................".
    cPix = cPix + "...........................##########...........................".
    cPix = cPix + "...........................##########...........................".
    cPix = cPix + ".............................######.............................".
    cPix = cPix + ".............................######.............................".
    cPix = cPix + ".............................######.............................".
    cPix = cPix + ".............................######.....####....................".
    cPix = cPix + "........................####################....................".
    cPix = cPix + "........................####################....................".
    cPix = cPix + "........................####################....................".
    cPix = cPix + "....................########################....................".
    cPix = cPix + "....................########################....................".
    cPix = cPix + "....................########################....................".
    cPix = cPix + "....................########################....................".
    cPix = cPix + "....................########################....................".
    cPix = cPix + "....................########################....................".
    cPix = cPix + "....................########################....................".
    cPix = cPix + "....................########################....................".
    cPix = cPix + "....................########################....................".
    cPix = cPix + "....................########################....................".
    cPix = cPix + "....................########################....................".
    cPix = cPix + "....................########################....................".
    cPix = cPix + "....................########################....................".
    cPix = cPix + "....................########################....................".
    cPix = cPix + "....................########################....................".
    cPix = cPix + "....................########################....................".
    cPix = cPix + "....................########################....................".
    cPix = cPix + "....................########################....................".
    cPix = cPix + "....................########################....................".
    cPix = cPix + "....................########################....................".
    cPix = cPix + "....................########################....................".
    cPix = cPix + "....................########################....................".
    cPix = cPix + "....................#########......######.......................".
    cPix = cPix + "....................#########......######.......................".
    cPix = cPix + "....................#########......######.......................".
    cPix = cPix + "....................#########......######.......................".
    cPix = cPix + ".......................######......######.......................".
    cPix = cPix + ".......................######......######.......................".
    cPix = cPix + ".......................######......######.......................".
    cPix = cPix + ".......................######......######.......................".
    cPix = cPix + ".......................######......######.......................".
    cPix = cPix + ".......................######......######.......................".
    cPix = cPix + ".......................######......######.......................".
    cPix = cPix + ".......................######......######.......................".
    cPix = cPix + ".......................######......######.......................".
    cPix = cPix + ".......................######......######.......................".
    cPix = cPix + ".......................######......######.......................".
    cPix = cPix + ".......................######......######.......................".
    cPix = cPix + ".......................######......######.......................".
    cPix = cPix + ".......................######......######.......................".
    cPix = cPix + ".......................######......######.......................".
    cPix = cPix + ".......................######......######.......................".
    cPix = cPix + "...................................######.......................".

    oForm:LoadSprite({&SPR-ENTITY}, 1, {&ART-SIZE}, {&ART-SIZE}, cPix).
END PROCEDURE.

/* --------------------------- textures --------------------------- */
/* Procedural textures, painted fresh on every run: noise, damp stains
   and carpet blots change each time. A texture is {&ART-SIZE} x {&ART-SIZE}
   RGB integers (R * 65536 + G * 256 + B), row by row, sent to the engine
   with SendTexture. */

/* Work buffer shared by the Paint* procedures. It is a module variable, not
   a parameter: copying a {&TEX-PIXELS}-entry extent (to a RUN or to a .NET
   int[]) overflows the default -s stack. */
DEFINE VARIABLE iTex AS INTEGER NO-UNDO EXTENT {&TEX-PIXELS}.

/* Packs a colour, clamping each channel to 0..255 */
FUNCTION Rgb RETURNS INTEGER (piR AS INTEGER, piG AS INTEGER, piB AS INTEGER):
    ASSIGN
        piR = MAXIMUM(0, MINIMUM(255, piR))
        piG = MAXIMUM(0, MINIMUM(255, piG))
        piB = MAXIMUM(0, MINIMUM(255, piB)).
    RETURN piR * 65536 + piG * 256 + piB.
END FUNCTION.

FUNCTION RedOf RETURNS INTEGER (piC AS INTEGER):
    RETURN INTEGER(TRUNCATE(piC / 65536, 0)) MOD 256.
END FUNCTION.

FUNCTION GreenOf RETURNS INTEGER (piC AS INTEGER):
    RETURN INTEGER(TRUNCATE(piC / 256, 0)) MOD 256.
END FUNCTION.

FUNCTION BlueOf RETURNS INTEGER (piC AS INTEGER):
    RETURN piC MOD 256.
END FUNCTION.

/* Integer division truncating toward zero, like C# */
FUNCTION IDiv RETURNS INTEGER (piA AS INTEGER, piB AS INTEGER):
    RETURN INTEGER(TRUNCATE(piA / piB, 0)).
END FUNCTION.

/* Random offset in -piAmp..+piAmp */
FUNCTION TexNoise RETURNS INTEGER (piAmp AS INTEGER):
    RETURN RANDOM(0, 2 * piAmp) - piAmp.
END FUNCTION.

/* 1-based index of pixel (x, y) in a texture extent */
FUNCTION TexIndex RETURNS INTEGER (piX AS INTEGER, piY AS INTEGER):
    RETURN piY * {&ART-SIZE} + piX + 1.
END FUNCTION.

/* Yellow-green wallpaper: vertical stripes, staggered diamonds and a
   baseboard; pillars are plain. Both get damp stains. */
PROCEDURE PaintWall:
    DEFINE INPUT  PARAMETER plPillar AS LOGICAL NO-UNDO.

    DEFINE VARIABLE iX     AS INTEGER NO-UNDO.
    DEFINE VARIABLE iY     AS INTEGER NO-UNDO.
    DEFINE VARIABLE iR     AS INTEGER NO-UNDO.
    DEFINE VARIABLE iG     AS INTEGER NO-UNDO.
    DEFINE VARIABLE iB     AS INTEGER NO-UNDO.
    DEFINE VARIABLE iSx    AS INTEGER NO-UNDO.
    DEFINE VARIABLE iDy    AS INTEGER NO-UNDO.
    DEFINE VARIABLE iCx    AS INTEGER NO-UNDO.
    DEFINE VARIABLE iNoise AS INTEGER NO-UNDO.

    DO iY = 0 TO {&ART-SIZE} - 1:
        DO iX = 0 TO {&ART-SIZE} - 1:
            IF plPillar THEN
                ASSIGN iR = 88  iG = 122  iB = 52.
            ELSE DO:
                ASSIGN
                    iR  = 104
                    iG  = 142
                    iB  = 62
                    iSx = iX MOD 16.

                /* dark double line every 16 px, light line in between */
                IF iSx <= 1 THEN
                    ASSIGN iR = iR - 18  iG = iG - 22  iB = iB - 12.
                ELSE IF iSx = 8 THEN
                    ASSIGN iR = iR + 10  iG = iG + 12  iB = iB + 6.

                /* small diamonds, shifted on alternate 12-px bands */
                ASSIGN
                    iDy = iY MOD 12
                    iCx = IF IDiv(iY, 12) MOD 2 = 0 THEN 4 ELSE 12.
                IF ABSOLUTE(iSx - iCx) + ABSOLUTE(iDy - 6) = 2 THEN
                    ASSIGN iR = iR - 14  iG = iG - 16  iB = iB - 9.
            END.

            iNoise = TexNoise(7).
            ASSIGN
                iR = iR + iNoise
                iG = iG + iNoise
                iB = iB + IDiv(iNoise, 2).

            /* baseboard: light top edge, then dark */
            IF iY = {&ART-SIZE} - 6 THEN
                ASSIGN iR = 82  iG = 106  iB = 50.
            ELSE IF iY > {&ART-SIZE} - 6 THEN
                ASSIGN iR = 52  iG = 72  iB = 34.

            iTex[TexIndex(iX, iY)] = Rgb(iR, iG, iB).
        END.
    END.

    RUN AddDampStains.
END PROCEDURE.

/* Three oval stains, up to 22% darker (and a bit less blue) at the centre */
PROCEDURE AddDampStains:
    DEFINE VARIABLE iStain AS INTEGER NO-UNDO.
    DEFINE VARIABLE iCx    AS INTEGER NO-UNDO.
    DEFINE VARIABLE iCy    AS INTEGER NO-UNDO.
    DEFINE VARIABLE iRad   AS INTEGER NO-UNDO.
    DEFINE VARIABLE iX     AS INTEGER NO-UNDO.
    DEFINE VARIABLE iY     AS INTEGER NO-UNDO.
    DEFINE VARIABLE iI     AS INTEGER NO-UNDO.
    DEFINE VARIABLE iC     AS INTEGER NO-UNDO.
    DEFINE VARIABLE dDist  AS DECIMAL NO-UNDO.
    DEFINE VARIABLE dK     AS DECIMAL NO-UNDO.

    DO iStain = 1 TO 3:
        ASSIGN
            iCx  = RANDOM(0, {&ART-SIZE} - 1)
            iCy  = RANDOM(IDiv({&ART-SIZE}, 3), {&ART-SIZE} - 9)
            iRad = RANDOM(5, 11).

        /* the oval is 1/SQRT(0.6) taller than wide: at most 15 rows away */
        DO iY = MAXIMUM(0, iCy - 15) TO MINIMUM({&ART-SIZE} - 1, iCy + 15):
            DO iX = MAXIMUM(0, iCx - iRad) TO MINIMUM({&ART-SIZE} - 1, iCx + iRad):
                dDist = SQRT((iX - iCx) * (iX - iCx) + (iY - iCy) * (iY - iCy) * 0.6).
                IF dDist >= iRad THEN NEXT.

                ASSIGN
                    dK = 1.0 - 0.22 * (1.0 - dDist / iRad)
                    iI = TexIndex(iX, iY)
                    iC = iTex[iI].
                iTex[iI] = Rgb(INTEGER(TRUNCATE(RedOf(iC)   * dK, 0)),
                                INTEGER(TRUNCATE(GreenOf(iC) * dK, 0)),
                                INTEGER(TRUNCATE(BlueOf(iC)  * dK * 0.9, 0))).
            END.
        END.
    END.
END PROCEDURE.

/* Wallpaper with a dark framed doorway and a green EXIT sign */
PROCEDURE PaintExit:
    DEFINE VARIABLE iX AS INTEGER NO-UNDO.
    DEFINE VARIABLE iY AS INTEGER NO-UNDO.

    RUN PaintWall(FALSE).

    DO iY = 16 TO {&ART-SIZE} - 1:
        DO iX = 14 TO 49:
            iTex[TexIndex(iX, iY)] =
                IF iX < 17 OR iX > 46 OR iY < 19
                THEN Rgb(60, 84, 40)
                ELSE Rgb(14 + RANDOM(0, 3), 26 + RANDOM(0, 3), 12).
        END.
    END.

    RUN PaintExitSign.
END PROCEDURE.

/* "EXIT" in 7 px bold Arial, drawn with System.Drawing on an off-screen
   bitmap and copied as two colours: lit sign and dark lettering. */
PROCEDURE PaintExitSign:
    DEFINE VARIABLE oBmp  AS System.Drawing.Bitmap       NO-UNDO.
    DEFINE VARIABLE oGfx  AS System.Drawing.Graphics     NO-UNDO.
    DEFINE VARIABLE oFont AS System.Drawing.Font         NO-UNDO.
    DEFINE VARIABLE oFmt  AS System.Drawing.StringFormat NO-UNDO.
    DEFINE VARIABLE iX    AS INTEGER NO-UNDO.
    DEFINE VARIABLE iY    AS INTEGER NO-UNDO.

    ASSIGN
        oBmp  = NEW System.Drawing.Bitmap({&ART-SIZE}, {&ART-SIZE})
        oGfx  = System.Drawing.Graphics:FromImage(oBmp)
        oFont = NEW System.Drawing.Font("Arial", 7.0, System.Drawing.FontStyle:Bold,
                                        System.Drawing.GraphicsUnit:Pixel)
        oFmt  = NEW System.Drawing.StringFormat().

    ASSIGN
        oFmt:Alignment         = System.Drawing.StringAlignment:Center
        oFmt:LineAlignment     = System.Drawing.StringAlignment:Center
        oGfx:TextRenderingHint = System.Drawing.Text.TextRenderingHint:SingleBitPerPixelGridFit.

    oGfx:Clear(System.Drawing.Color:Black).
    oGfx:FillRectangle(System.Drawing.Brushes:Lime, 16, 3, 32, 11).
    oGfx:DrawString("EXIT", oFont, System.Drawing.Brushes:Black,
                    NEW System.Drawing.RectangleF(16.0, 3.0, 32.0, 11.0), oFmt).

    DO iY = 3 TO 13:
        DO iX = 16 TO 47:
            iTex[TexIndex(iX, iY)] =
                IF oBmp:GetPixel(iX, iY):G > 128
                THEN Rgb(120, 255, 90)
                ELSE Rgb(10, 40, 8).
        END.
    END.

    FINALLY:
        IF VALID-OBJECT(oFmt)  THEN oFmt:Dispose().
        IF VALID-OBJECT(oFont) THEN oFont:Dispose().
        IF VALID-OBJECT(oGfx)  THEN oGfx:Dispose().
        IF VALID-OBJECT(oBmp)  THEN oBmp:Dispose().
    END FINALLY.
END PROCEDURE.

/* Damp carpet: per-pixel noise on top of random 4x4 blots */
PROCEDURE PaintCarpet:
    DEFINE VARIABLE iBlot  AS INTEGER NO-UNDO EXTENT 256.
    DEFINE VARIABLE iI     AS INTEGER NO-UNDO.
    DEFINE VARIABLE iX     AS INTEGER NO-UNDO.
    DEFINE VARIABLE iY     AS INTEGER NO-UNDO.
    DEFINE VARIABLE iNoise AS INTEGER NO-UNDO.

    DO iI = 1 TO EXTENT(iBlot):
        iBlot[iI] = TexNoise(8).
    END.

    DO iY = 0 TO {&ART-SIZE} - 1:
        DO iX = 0 TO {&ART-SIZE} - 1:
            iNoise = TexNoise(12) + iBlot[IDiv(iY, 4) * 16 + IDiv(iX, 4) + 1].
            iTex[TexIndex(iX, iY)] = Rgb(62 + iNoise, 94 + iNoise, 42 + IDiv(iNoise, 2)).
        END.
    END.
END PROCEDURE.

/* Acoustic ceiling tile with a grid of holes; the light variant holds a
   fluorescent panel with darker gaps between the tubes. */
PROCEDURE PaintCeiling:
    DEFINE INPUT  PARAMETER plLight AS LOGICAL NO-UNDO.

    DEFINE VARIABLE iX     AS INTEGER NO-UNDO.
    DEFINE VARIABLE iY     AS INTEGER NO-UNDO.
    DEFINE VARIABLE iR     AS INTEGER NO-UNDO.
    DEFINE VARIABLE iG     AS INTEGER NO-UNDO.
    DEFINE VARIABLE iB     AS INTEGER NO-UNDO.
    DEFINE VARIABLE iBand  AS INTEGER NO-UNDO.
    DEFINE VARIABLE iNoise AS INTEGER NO-UNDO.

    DO iY = 0 TO {&ART-SIZE} - 1:
        DO iX = 0 TO {&ART-SIZE} - 1:
            ASSIGN iR = 168  iG = 182  iB = 132.

            IF iX < 2 OR iY < 2 THEN
                ASSIGN iR = 112  iG = 124  iB = 86.
            ELSE IF plLight AND iX > 6 AND iX < {&ART-SIZE} - 6
                            AND iY > 6 AND iY < {&ART-SIZE} - 6 THEN
                ASSIGN
                    iBand = IF iX MOD 12 < 2 THEN -18 ELSE 0
                    iR    = 222 + iBand
                    iG    = 255 + iBand
                    iB    = 205 + iBand.
            ELSE IF iX MOD 5 = 0 AND iY MOD 5 = 0 THEN
                ASSIGN iR = iR - 30  iG = iG - 30  iB = iB - 24.

            iNoise = TexNoise(4).
            iTex[TexIndex(iX, iY)] = Rgb(iR + iNoise, iG + iNoise, iB + iNoise).
        END.
    END.
END PROCEDURE.

/* Sends iTex to the engine as comma-separated RGB integers, built one row
   at a time so each CHARACTER stays short; the whole list goes in a LONGCHAR. */
PROCEDURE SendTexture:
    DEFINE INPUT PARAMETER piSlot AS INTEGER NO-UNDO.

    DEFINE VARIABLE lcCsv AS LONGCHAR  NO-UNDO.
    DEFINE VARIABLE cRow  AS CHARACTER NO-UNDO.
    DEFINE VARIABLE iX    AS INTEGER   NO-UNDO.
    DEFINE VARIABLE iY    AS INTEGER   NO-UNDO.

    DO iY = 0 TO {&ART-SIZE} - 1:
        cRow = "".
        DO iX = 0 TO {&ART-SIZE} - 1:
            cRow = cRow + (IF iX = 0 THEN "" ELSE ",") + STRING(iTex[TexIndex(iX, iY)]).
        END.
        lcCsv = lcCsv + (IF iY = 0 THEN "" ELSE ",") + cRow.
    END.

    oForm:LoadTexture(piSlot, lcCsv).
END PROCEDURE.

PROCEDURE LoadTextures:
    RUN PaintWall(FALSE).
    RUN SendTexture({&TEX-WALL}).

    RUN PaintWall(TRUE).
    RUN SendTexture({&TEX-PILLAR}).

    RUN PaintExit.
    RUN SendTexture({&TEX-EXIT}).

    RUN PaintCarpet.
    RUN SendTexture({&TEX-FLOOR}).

    RUN PaintCeiling(FALSE).
    RUN SendTexture({&TEX-CEILING}).

    RUN PaintCeiling(TRUE).
    RUN SendTexture({&TEX-LIGHT}).
END PROCEDURE.

/* ------------------------------ main ---------------------------- */
DEFINE VARIABLE iSeed AS INTEGER NO-UNDO.
DEFINE VARIABLE iJunk AS INTEGER NO-UNDO.

/* RANDOM is repeatable per session without -rand 2; burn a time-based amount */
DO iSeed = 1 TO TIME MOD 997 + MTIME MOD 113:
    iJunk = RANDOM(1, 2).
END.

oForm = NEW ABLRooms.GameForm().
RUN LoadArt.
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

