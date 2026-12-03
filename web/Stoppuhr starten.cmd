@echo off
rem ======================================================================
rem  Stoppuhr (portabel) - startet Stoppuhr.html als eigenes App-Fenster
rem  in Microsoft Edge oder Google Chrome. Keine Installation noetig.
rem  Stoppuhr.html muss im selben Ordner liegen wie diese Datei.
rem ======================================================================
setlocal
set "DATEI=%~dp0Stoppuhr.html"
if not exist "%DATEI%" (
  echo.
  echo  Stoppuhr.html wurde nicht gefunden.
  echo  Bitte beide Dateien im selben Ordner lassen.
  echo.
  pause
  exit /b 1
)

set "BROWSER="
for %%P in (
  "%ProgramFiles(x86)%\Microsoft\Edge\Application\msedge.exe"
  "%ProgramFiles%\Microsoft\Edge\Application\msedge.exe"
  "%LOCALAPPDATA%\Microsoft\Edge\Application\msedge.exe"
  "%ProgramFiles%\Google\Chrome\Application\chrome.exe"
  "%ProgramFiles(x86)%\Google\Chrome\Application\chrome.exe"
  "%LOCALAPPDATA%\Google\Chrome\Application\chrome.exe"
) do if not defined BROWSER if exist %%P set "BROWSER=%%~P"

set "URL=file:///%DATEI:\=/%"

if defined BROWSER (
  start "" "%BROWSER%" --app="%URL%" --window-size=420,720
) else (
  rem Kein Edge/Chrome gefunden: im Standardbrowser oeffnen
  start "" "%DATEI%"
)
exit /b 0
