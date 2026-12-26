@echo off
rem Starts the Pocket NAS server. The program folder under Program Files is read-only for
rem normal users, so keep the database in your own profile instead. Set POCKET_NAS_DATA_DIR
rem yourself before running this file to use a different folder.
title Pocket NAS
if not defined POCKET_NAS_DATA_DIR set "POCKET_NAS_DATA_DIR=%APPDATA%\PocketNAS"
if not exist "%POCKET_NAS_DATA_DIR%" mkdir "%POCKET_NAS_DATA_DIR%"

echo Pocket NAS is starting.
echo.
echo   Open this address in your browser:  http://127.0.0.1:8787
echo   Data is kept in:                     %POCKET_NAS_DATA_DIR%
echo.
echo   Leave this window open while you use Pocket NAS.
echo   Close it, or press Ctrl+C, to stop the server.
echo ----------------------------------------------------------------
"%~dp0pocket-nas-server.exe"
echo.
echo Pocket NAS stopped. Press any key to close this window.
pause >nul
