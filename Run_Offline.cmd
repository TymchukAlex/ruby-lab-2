@echo off
call "%~dp0Run.cmd" --offline %*
exit /b %ERRORLEVEL%
