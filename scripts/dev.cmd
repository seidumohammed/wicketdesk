@echo off
rem Runs a command with Elixir on the path and build files outside OneDrive.
rem   scripts\dev mix phx.server
rem   scripts\dev mix check
setlocal
set "TOOLS=%USERPROFILE%\.elixir-install\installs"
if exist "%TOOLS%\otp\29.1\bin" set "PATH=%TOOLS%\elixir\1.20.5-otp-29\bin;%TOOLS%\otp\29.1\bin;%PATH%"
if not defined MIX_BUILD_ROOT set "MIX_BUILD_ROOT=%USERPROFILE%\.wicketdesk\build"
cd /d "%~dp0.."
call %*
exit /b %errorlevel%
