@echo off
rem Lance cleanup-gcp.ps1 depuis l'invite de commandes (CMD).
rem Exemple : scripts\cleanup-gcp.cmd -ProjectId mon-projet -GithubRepo mon-compte/hello-gke
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0cleanup-gcp.ps1" %*
exit /b %ERRORLEVEL%
