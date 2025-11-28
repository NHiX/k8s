@echo off
REM Script de compilation pour HC Manager (Windows)
REM Necessite Strawberry Perl (ou ActivePerl) avec PAR::Packer installe.

echo Verification de l'installation de 'pp' (PAR::Packer)...
where pp >nul 2>nul
if %errorlevel% neq 0 (
    echo ERREUR: La commande 'pp' est introuvable.
    echo.
    echo Veuillez installer PAR::Packer.
    echo Si vous utilisez Strawberry Perl, executez :
    echo     cpanm PAR::Packer
    echo.
    pause
    exit /b 1
)

echo.
echo Compilation de HC Manager en cours...
echo Source : hc-manager-src\hc-manager.pl
echo Inclus  : hc-manager-src\lang (vers lang/)
echo Sortie : hc-manager.exe
echo.

REM Compilation avec integration des fichiers de langue
pp -a "hc-manager-src/lang;lang" -o hc-manager.exe hc-manager-src/hc-manager.pl

if %errorlevel% equ 0 (
    echo.
    echo SUCCES : L'executable 'hc-manager.exe' a ete cree.
    echo Vous pouvez maintenant le distribuer avec ses DLLs integrees.
) else (
    echo.
    echo ECHEC : La compilation a rencontre une erreur.
)

pause
