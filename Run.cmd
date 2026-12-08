@echo off
setlocal
pushd "%~dp0" || exit /b 1
set "RESULT=1"
set "LOCAL_RUBY=%~dp0..\..\.runtime\rubyinstaller-3.4.13-1-x64\bin\ruby.exe"
if exist "%LOCAL_RUBY%" goto bundled
where ruby >nul 2>&1
if errorlevel 1 goto missing
call bundle check
if not errorlevel 1 goto run
call bundle install
if errorlevel 1 goto finish
:run
call bundle exec ruby main.rb %*
set "RESULT=%ERRORLEVEL%"
goto finish
:bundled
set "RUBYOPT="
"%LOCAL_RUBY%" main.rb %*
set "RESULT=%ERRORLEVEL%"
goto finish
:missing
echo Install Ruby 3.4 with RubyInstaller, then double-click Run.cmd.
:finish
if not "%RESULT%"=="0" echo If the website is unreachable, use Run_Offline.cmd.
popd
pause
exit /b %RESULT%
