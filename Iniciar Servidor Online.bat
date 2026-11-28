@echo off
title Super Smash Balls - Servidor Online
cd /d "%~dp0server"
if not exist node_modules call npm install --no-audit --no-fund
call npm start
pause
