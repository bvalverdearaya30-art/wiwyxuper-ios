@echo off
setlocal
cd /d "%~dp0"

echo.
echo WiwyXuper iOS 2.0.7 - publicar en GitHub para compilar el IPA
echo.
set /p REPO="Pega la URL de tu repo GitHub vacio: "

if "%REPO%"=="" (
  echo No se recibio URL.
  pause
  exit /b 1
)

git rev-parse --is-inside-work-tree >nul 2>&1
if errorlevel 1 git init

git config user.name "WiwyXuper"
git config user.email "wiwy@example.invalid"

git add -A
git commit -m "WiwyXuper iOS 2.0.7 catalogo completo" 2>nul
git branch -M main

git remote remove origin >nul 2>&1
git remote add origin "%REPO%"

echo.
echo Subiendo proyecto...
git push -u origin main

echo.
echo Si el push termino bien, entra a GitHub - Actions y descarga el IPA.
pause
