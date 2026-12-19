@echo off
rem Copy fonts / web / logo images from the existing steplog project into app\
set SRC=C:\Users\81809\Desktop\ai-app\steplog
set DST=%~dp0..\app

echo Copying from %SRC% ...
xcopy /E /I /Y /Q "%SRC%\web" "%DST%\web"
xcopy /E /I /Y /Q "%SRC%\fonts" "%DST%\fonts"
xcopy /E /I /Y /Q "%SRC%\assets" "%DST%\assets"
copy /Y "%SRC%\.metadata" "%DST%\.metadata" >nul 2>nul
copy /Y "%SRC%\analysis_options.yaml" "%DST%\analysis_options.yaml" >nul 2>nul

echo.
echo Check these exist now:
echo   app\web\index.html
echo   app\fonts\NotoSansJP-Regular.ttf
echo   app\fonts\NotoSansJP-Bold.ttf
echo   app\assets\images\steplog_logo.png  (if you have the logo)
echo.
echo Done.
pause
