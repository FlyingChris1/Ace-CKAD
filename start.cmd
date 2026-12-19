@echo off
rem Startet das Lab und oeffnet es im Browser.  "start.cmd app" oeffnet ein eigenes Fenster,
rem in dem auch Strg+W, Strg+T und Strg+N im Terminal ankommen.
setlocal
cd /d "%~dp0"
if "%ACE_PORT%"=="" set ACE_PORT=8088
docker info >nul 2>&1
if errorlevel 1 (
  echo Docker laeuft nicht. Bitte Docker Desktop starten und noch einmal versuchen.
  pause
  exit /b 1
)
docker compose up -d --build --wait --wait-timeout 600
if errorlevel 1 (
  echo.
  echo Das Lab konnte nicht gestartet werden. Details: docker compose logs
  pause
  exit /b 1
)
if /i "%~1"=="app" (
  start "" msedge --app=http://localhost:%ACE_PORT%
) else (
  start "" http://localhost:%ACE_PORT%
)
