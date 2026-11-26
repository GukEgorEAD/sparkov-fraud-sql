@echo off
rem Run the whole project on Windows: double-click this file or run it from cmd.
rem Before running: put fraudTrain.csv and fraudTest.csv into the data folder.

chcp 65001 > nul
cd /d "%~dp0"
set PGCLIENTENCODING=UTF8
set PATH=C:\Program Files\PostgreSQL\17\bin;%PATH%
set PGUSER=postgres
set /p PGPASSWORD=Password for user postgres:

if not exist output mkdir output
createdb fraud 2> nul

for %%f in (01_load_raw 02_profiling 03_model 04_integrity_checks 05_features 06_fraud_analysis 07_rules) do (
    echo.
    echo ===== %%f
    psql -d fraud -v ON_ERROR_STOP=1 -q -f sql\%%f.sql || goto :error
)

python python\validate_with_pandas.py || goto :error
python python\plots.py || goto :error
python python\summary.py
echo.
echo Done.
pause
exit /b 0

:error
echo.
echo Step failed, see the message above.
pause
exit /b 1
