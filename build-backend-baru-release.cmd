@echo off
setlocal EnableExtensions
cd /d "%~dp0"
if not exist "config\backend-public.json" (
  echo ERROR: config\backend-public.json tidak ditemukan.
  exit /b 1
)
call flutter pub get --enforce-lockfile
if errorlevel 1 exit /b 1
set "BUILD_FAILED=0"
rem Satu arsitektur setiap build: hindari beberapa AOT snapshotter bersamaan.
call :build_one android-arm64 arm64
if errorlevel 1 set "BUILD_FAILED=1"
call :build_one android-arm arm32
if errorlevel 1 set "BUILD_FAILED=1"
if "%BUILD_FAILED%"=="1" (
  echo Ada build yang gagal. Hanya APK dengan pesan BERHASIL di atas yang diperbarui.
  exit /b 1
)
echo.
echo Build selesai. Pilih ARM64 untuk Android 64-bit atau ARM32 untuk Android 32-bit.
echo Folder: %CD%\build\app\outputs\flutter-apk
exit /b 0

:build_one
set "APK_TARGET=%~1"
set "APK_LABEL=%~2"
echo.
echo Menyiapkan APK %APK_LABEL% - build arsitektur satu per satu...
call flutter build apk --release --no-pub --no-tree-shake-icons --target-platform=%APK_TARGET% --build-name=1.0.23 --build-number=24 --dart-define-from-file=config/backend-public.json
if errorlevel 1 (
  echo GAGAL: %APK_LABEL%. APK untuk arsitektur ini tidak diperbarui.
  exit /b 1
)
if not exist "build\app\outputs\flutter-apk\app-release.apk" (
  echo GAGAL: file APK hasil build tidak ditemukan.
  exit /b 1
)
copy /y "build\app\outputs\flutter-apk\app-release.apk" "build\app\outputs\flutter-apk\Kasir-Zela-1.0.23-%APK_LABEL%.apk" >nul
if errorlevel 1 exit /b 1
echo BERHASIL: %CD%\build\app\outputs\flutter-apk\Kasir-Zela-1.0.23-%APK_LABEL%.apk
exit /b 0
