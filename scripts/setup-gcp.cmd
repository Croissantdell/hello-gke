@echo off
rem Lance setup-gcp.ps1 depuis l'invite de commandes (CMD), sans changer la strategie d'execution du poste.
rem Exemple : scripts\setup-gcp.cmd -ProjectId mon-projet -GithubRepo mon-compte/hello-gke
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0setup-gcp.ps1" %*
exit /b %ERRORLEVEL%
