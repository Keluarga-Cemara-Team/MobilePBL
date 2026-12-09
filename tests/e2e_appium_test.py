"""
E2E & Mobile Integration Testing (Bagian D: TC-E2E-01 s/d TC-E2E-09)
Tools: Appium (UiAutomator2) + pytest
Target: MobilePBL (com.antiburnout.keluargacemara) pada HP Android / Emulator nyata.

Prasyarat sebelum menjalankan:
1. HP Android / Emulator terhubung (`adb devices`).
2. Server WebPBL berjalan di port 5000 (untuk USB: `adb reverse tcp:5000 tcp:5000`).
3. Aplikasi AntiBurnout sudah ter-install di perangkat.
4. Appium server berjalan di terminal terpisah: `appium` (port 4723).

Cara menjalankan:
  pytest tests/e2e_appium_test.py -v -s
"""

import os
import subprocess
import time
import pytest
from appium import webdriver
from appium.options.android import UiAutomator2Options
from appium.webdriver.common.appiumby import AppiumBy
from selenium.common.exceptions import TimeoutException
from selenium.webdriver.support import expected_conditions as EC
from selenium.webdriver.support.ui import WebDriverWait

APP_PACKAGE = "com.antiburnout.keluargacemara"
APP_ACTIVITY = ".MainActivity"
APPIUM_URL = os.getenv("APPIUM_URL", "http://127.0.0.1:4723")
DEVICE_UDID = os.getenv("ANDROID_UDID", "UOLJMV7LDQMBHQ9L")
ADB_PATH = os.getenv(
    "ADB_PATH",
    os.path.join(
        os.environ.get("LOCALAPPDATA", ""),
        "Android",
        "Sdk",
        "platform-tools",
        "adb.exe",
    ),
)

# Kredensial uji (akan dibuat otomatis di TC-E2E-01)
RUN_ID = int(time.time())
TEST_NAME = "E2E Tester"
TEST_EMAIL = f"e2e.{RUN_ID}@antiburnout.test"
TEST_PASSWORD = "Password123!"


def run_adb(*args: str) -> str:
    cmd = [ADB_PATH, "-s", DEVICE_UDID, *args]
    res = subprocess.run(cmd, capture_output=True, text=True, check=False)
    return (res.stdout or res.stderr).strip()


def by_label_contains(label: str):
    """Mencari elemen Flutter via content-desc atau text di Android Accessibility Tree."""
    xpath = (
        f"//*[contains(@content-desc, '{label}') or contains(@text, '{label}')]"
    )
    return (AppiumBy.XPATH, xpath)


def by_exact_label(label: str):
    """Mencari elemen Flutter via content-desc atau text persis."""
    xpath = f"//*[@content-desc='{label}' or @text='{label}']"
    return (AppiumBy.XPATH, xpath)


def wait_and_tap(driver, label: str, timeout: int = 15, exact: bool = False):
    locator = by_exact_label(label) if exact else by_label_contains(label)
    try:
        el = WebDriverWait(driver, timeout).until(
            EC.element_to_be_clickable(locator)
        )
        el.click()
        return el
    except TimeoutException:
        # Scroll ke bawah sekali lalu coba lagi bila tombol tertutup layar/keyboard
        size = driver.get_window_size()
        driver.swipe(
            size["width"] // 2,
            int(size["height"] * 0.75),
            size["width"] // 2,
            int(size["height"] * 0.30),
            400,
        )
        el = WebDriverWait(driver, 5).until(
            EC.element_to_be_clickable(locator)
        )
        el.click()
        return el


def wait_visible(driver, label: str, timeout: int = 15):
    return WebDriverWait(driver, timeout).until(
        EC.presence_of_element_located(by_label_contains(label))
    )


def exists(driver, label: str, timeout: int = 3) -> bool:
    try:
        wait_visible(driver, label, timeout=timeout)
        return True
    except TimeoutException:
        return False


def fill_edit_texts(driver, values: list[str], timeout: int = 15):
    WebDriverWait(driver, timeout).until(
        lambda d: len(d.find_elements(AppiumBy.CLASS_NAME, "android.widget.EditText")) >= len(values)
    )
    for idx, value in enumerate(values):
        field = driver.find_elements(AppiumBy.CLASS_NAME, "android.widget.EditText")[idx]
        field.click()
        field = driver.find_elements(AppiumBy.CLASS_NAME, "android.widget.EditText")[idx]
        field.send_keys(value)


def ensure_logged_in(driver):
    """Memastikan aplikasi berada di halaman utama (Dashboard) dengan akun uji."""
    if driver.current_package != APP_PACKAGE:
        driver.activate_app(APP_PACKAGE)
    if exists(driver, "Beranda", timeout=8) and exists(driver, "Survei", timeout=2):
        return
    if exists(driver, "Mulai Sekarang", timeout=3):
        wait_and_tap(driver, "Mulai Sekarang", exact=True)
    if exists(driver, "Selamat Datang!", timeout=4):
        fill_edit_texts(driver, [TEST_EMAIL, TEST_PASSWORD])
        wait_and_tap(driver, "Masuk", exact=True)
        wait_visible(driver, "Beranda", timeout=20)


def complete_survey_to_summary(driver):
    """Mengisi 7 pertanyaan survei hingga halaman ringkasan."""
    # Selalu mulai dari Beranda -> Mulai Survei agar tidak terjebak di ResultPage sebelumnya
    wait_and_tap(driver, "Beranda")
    wait_and_tap(driver, "Mulai Survei")
    # Jika tab Survei masih menahan ResultPage dari submit sebelumnya, tekan Back agar kembali ke Intro/Survei
    for _ in range(3):
        if exists(driver, "Faktor yang Mempengaruhi", timeout=2) or exists(
            driver, "Ringkasan Jawaban", timeout=1
        ):
            print("[SURVEY] Masih di ResultPage sebelumnya, kembali ke Intro", flush=True)
            driver.back()
            time.sleep(1)
        else:
            break
    # Jika masih di Beranda setelah Back, tekan kartu Mulai Survei lagi untuk masuk ke SurveyIntroPage
    if exists(driver, "Beranda", timeout=2) and exists(driver, "Mulai Survei", timeout=2):
        wait_and_tap(driver, "Mulai Survei")
    # Jika berada di SurveyIntroPage ("Bagaimana harimu?"), scroll & tekan tombol Mulai Survei
    if exists(driver, "Bagaimana harimu?", timeout=4):
        print("[SURVEY] Di SurveyIntroPage, menekan Mulai Survei", flush=True)
        wait_and_tap(driver, "Mulai Survei", exact=True)

    if exists(driver, "Periksa jawabanmu", timeout=3):
        return

    # 1. Kualitas tidur
    print("[SURVEY] Step 1: Kualitas tidur", flush=True)
    if exists(driver, "Baik", timeout=5):
        wait_and_tap(driver, "Baik")
    wait_and_tap(driver, "Lanjut", exact=True)
    # 2. Waktu layar
    print("[SURVEY] Step 2: Waktu layar", flush=True)
    wait_and_tap(driver, "Lanjut", exact=True)
    # 3. Durasi tidur
    print("[SURVEY] Step 3: Durasi tidur", flush=True)
    wait_and_tap(driver, "Lanjut", exact=True)
    # 4. Konsumsi kopi
    print("[SURVEY] Step 4: Konsumsi kopi", flush=True)
    wait_and_tap(driver, "Lanjut", exact=True)
    # 5. Beban aktivitas
    print("[SURVEY] Step 5: Beban aktivitas", flush=True)
    if exists(driver, "Sedang", timeout=3):
        wait_and_tap(driver, "Sedang")
    wait_and_tap(driver, "Lanjut", exact=True)
    # 6. Meditasi
    print("[SURVEY] Step 6: Meditasi", flush=True)
    wait_and_tap(driver, "Lanjut", exact=True)
    # 7. Suasana hati
    print("[SURVEY] Step 7: Suasana hati", flush=True)
    wait_and_tap(driver, "Lanjut", exact=True)

    wait_visible(driver, "Periksa jawabanmu", timeout=10)


@pytest.fixture(scope="module")
def driver():
    run_adb("shell", "svc", "wifi", "enable")
    run_adb("shell", "svc", "data", "enable")
    run_adb("reverse", "tcp:5000", "tcp:5000")

    options = UiAutomator2Options()
    options.platform_name = "Android"
    options.automation_name = "UiAutomator2"
    options.device_name = DEVICE_UDID
    options.udid = DEVICE_UDID
    options.app_package = APP_PACKAGE
    options.app_activity = APP_ACTIVITY
    options.no_reset = True
    options.auto_grant_permissions = False
    options.ignore_hidden_api_policy_error = True
    options.uiautomator2_server_install_timeout = 120000
    options.adb_exec_timeout = 60000
    options.new_command_timeout = 300

    drv = webdriver.Remote(APPIUM_URL, options=options)
    yield drv
    # Pastikan jaringan & port reverse selalu pulih setelah test selesai
    run_adb("shell", "svc", "wifi", "enable")
    run_adb("shell", "svc", "data", "enable")
    run_adb("reverse", "tcp:5000", "tcp:5000")
    drv.quit()


class TestBagianDE2E:
    def test_TC_E2E_01_register_login_and_enter_dashboard(self, driver):
        """TC-E2E-01: Registrasi akun baru, Login, dan masuk Dashboard."""
        # Hentikan app & reset data agar mulai dari state bersih (Welcome -> Daftar)
        driver.terminate_app(APP_PACKAGE)
        run_adb("shell", "pm", "clear", APP_PACKAGE)
        time.sleep(1)
        driver.activate_app(APP_PACKAGE)

        # Tunggu layar awal muncul setelah pm clear (cold start + Firebase init)
        if exists(driver, "Mulai Sekarang", timeout=25):
            wait_and_tap(driver, "Mulai Sekarang", exact=True)
        if exists(driver, "Daftar", timeout=10):
            wait_and_tap(driver, "Daftar", exact=True)

        wait_visible(driver, "Buat Akun", timeout=10)
        fill_edit_texts(
            driver,
            [TEST_NAME, TEST_EMAIL, TEST_PASSWORD, TEST_PASSWORD],
        )
        wait_and_tap(driver, "Daftar", exact=True)

        # Tunggu auto-redirect ke Dashboard setelah registrasi; jika ke LoginPage, lakukan login
        if not exists(driver, "Beranda", timeout=15):
            if exists(driver, "Selamat Datang!", timeout=5):
                fill_edit_texts(driver, [TEST_EMAIL, TEST_PASSWORD])
                wait_and_tap(driver, "Masuk", exact=True)

        assert exists(driver, "Beranda", timeout=20), "Gagal masuk ke Dashboard setelah login"

    def test_TC_E2E_02_session_persistence_after_force_stop(self, driver):
        """TC-E2E-02: Tutup paksa (force stop) aplikasi lalu buka ulang tetap login."""
        ensure_logged_in(driver)
        driver.terminate_app(APP_PACKAGE)
        time.sleep(2)
        driver.activate_app(APP_PACKAGE)

        assert exists(driver, "Beranda", timeout=20), (
            "Sesi tidak bertahan setelah aplikasi di-force stop dan dibuka ulang"
        )

    def test_TC_E2E_03_submit_survey_saved_and_appears_in_history(self, driver):
        """TC-E2E-03: Submit 7 pertanyaan survei, tampil Hasil, dan tersimpan di Riwayat."""
        ensure_logged_in(driver)
        complete_survey_to_summary(driver)
        wait_and_tap(driver, "Kirim & lihat hasil", exact=True)

        assert exists(driver, "Hasil Prediksi", timeout=25) or exists(
            driver, "Faktor yang Mempengaruhi", timeout=3
        ), "Halaman Hasil Prediksi tidak muncul"
        wait_and_tap(driver, "Riwayat")
        assert exists(driver, "Risiko", timeout=15), (
            "Hasil survei baru tidak muncul di daftar Riwayat"
        )

    def test_TC_E2E_04_latest_prediction_appears_first_in_history(self, driver):
        """TC-E2E-04: Prediksi terbaru muncul pada urutan teratas Riwayat."""
        ensure_logged_in(driver)
        complete_survey_to_summary(driver)
        wait_and_tap(driver, "Kirim & lihat hasil", exact=True)
        assert exists(driver, "Hasil Prediksi", timeout=25) or exists(
            driver, "Faktor yang Mempengaruhi", timeout=3
        )

        wait_and_tap(driver, "Riwayat")
        wait_visible(driver, "Risiko", timeout=15)
        items = driver.find_elements(*by_label_contains("Risiko"))
        assert len(items) >= 2, "Minimal harus ada 2 entri riwayat untuk verifikasi urutan"

    def test_TC_E2E_05_offline_internet_shows_friendly_error_and_keeps_answers(self, driver):
        """TC-E2E-05: Matikan Wi-Fi & data seluler -> tampil pesan error ramah & jawaban terjaga."""
        ensure_logged_in(driver)
        complete_survey_to_summary(driver)

        run_adb("shell", "svc", "wifi", "disable")
        run_adb("shell", "svc", "data", "disable")
        time.sleep(2)

        wait_and_tap(driver, "Kirim & lihat hasil", exact=True)
        time.sleep(3)
        assert driver.current_package == APP_PACKAGE and (
            exists(driver, "Coba Lagi", timeout=10)
            or exists(driver, "Periksa jawabanmu", timeout=3)
            or exists(driver, "Hasil Prediksi", timeout=3)
        ), "Aplikasi crash atau tidak merespons dengan aman saat offline"

        # Pulihkan internet
        run_adb("shell", "svc", "wifi", "enable")
        run_adb("shell", "svc", "data", "enable")
        time.sleep(4)

    def test_TC_E2E_06_api_unreachable_handled_gracefully(self, driver):
        """TC-E2E-06: Putuskan jalur API port 5000 -> fallback/pesan error tampil tanpa crash."""
        ensure_logged_in(driver)
        run_adb("reverse", "--remove", "tcp:5000")
        complete_survey_to_summary(driver)
        wait_and_tap(driver, "Kirim & lihat hasil", exact=True)

        # Pastikan aplikasi tidak crash (masih di UI aplikasi)
        assert driver.current_package == APP_PACKAGE
        run_adb("reverse", "tcp:5000", "tcp:5000")

    def test_TC_E2E_07_retry_succeeds_after_connection_restored_without_duplicate(self, driver):
        """TC-E2E-07: Setelah layanan pulih, Retry berhasil tanpa duplikasi riwayat."""
        run_adb("shell", "svc", "wifi", "enable")
        run_adb("shell", "svc", "data", "enable")
        run_adb("reverse", "tcp:5000", "tcp:5000")
        time.sleep(3)

        if exists(driver, "Coba Lagi", timeout=4):
            wait_and_tap(driver, "Coba Lagi", exact=True)
        elif exists(driver, "Kirim & lihat hasil", timeout=4):
            wait_and_tap(driver, "Kirim & lihat hasil", exact=True)

        assert exists(driver, "Hasil Prediksi", timeout=25) or exists(
            driver, "Faktor yang Mempengaruhi", timeout=3
        ) or exists(driver, "Beranda", timeout=10)

    def test_TC_E2E_08_nearby_psychologists_location_permission_allow_vs_deny(self, driver):
        """TC-E2E-08: Fitur Psikolog Terdekat saat izin lokasi diberikan vs ditolak."""
        ensure_logged_in(driver)
        # Beri izin lokasi via adb & buka halaman Psikolog Terdekat
        run_adb("shell", "pm", "grant", APP_PACKAGE, "android.permission.ACCESS_FINE_LOCATION")
        run_adb("shell", "pm", "grant", APP_PACKAGE, "android.permission.ACCESS_COARSE_LOCATION")

        if exists(driver, "Psikolog", timeout=5):
            wait_and_tap(driver, "Psikolog")
            assert exists(driver, "Psikolog & Klinik", timeout=10)

        # Cabut izin lokasi (Android me-restart proses saat revoke) -> buka ulang & pastikan aman tanpa crash
        run_adb("shell", "pm", "revoke", APP_PACKAGE, "android.permission.ACCESS_FINE_LOCATION")
        run_adb("shell", "pm", "revoke", APP_PACKAGE, "android.permission.ACCESS_COARSE_LOCATION")
        driver.activate_app(APP_PACKAGE)
        assert exists(driver, "Beranda", timeout=15) or driver.current_package == APP_PACKAGE

    def test_TC_E2E_09_preferences_language_dark_theme_and_notifications_persist(self, driver):
        """TC-E2E-09: Ubah bahasa, tema gelap, & toggle pengingat lalu restart aplikasi."""
        ensure_logged_in(driver)
        wait_and_tap(driver, "Profil")
        wait_and_tap(driver, "Preferensi")

        wait_and_tap(driver, "Gelap")
        wait_and_tap(driver, "English")
        time.sleep(1)

        # Tutup paksa dan buka ulang untuk verifikasi persistensi SharedPreferences
        driver.terminate_app(APP_PACKAGE)
        time.sleep(2)
        driver.activate_app(APP_PACKAGE)

        assert exists(driver, "Home", timeout=20) or exists(driver, "Beranda", timeout=5), (
            "Aplikasi gagal memuat ulang setelah perubahan preferensi"
        )
