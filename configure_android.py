import os, re

manifest_path = "android/app/src/main/AndroidManifest.xml"
with open(manifest_path, "r", encoding="utf-8") as f:
    xml = f.read()

permissions = '''
    <uses-permission android:name="android.permission.INTERNET"/>
    <uses-permission android:name="android.permission.CAMERA"/>
    <uses-permission android:name="android.permission.RECORD_AUDIO"/>
    <uses-permission android:name="android.permission.MODIFY_AUDIO_SETTINGS"/>
    <uses-permission android:name="android.permission.BLUETOOTH"/>
    <uses-permission android:name="android.permission.BLUETOOTH_CONNECT"/>
    <uses-permission android:name="android.permission.WAKE_LOCK"/>
    <uses-permission android:name="android.permission.VIBRATE"/>
    <uses-permission android:name="android.permission.POST_NOTIFICATIONS"/>
    <uses-permission android:name="android.permission.USE_FULL_SCREEN_INTENT"/>
    <uses-permission android:name="android.permission.SYSTEM_ALERT_WINDOW"/>
    <uses-permission android:name="android.permission.FOREGROUND_SERVICE"/>
    <uses-permission android:name="android.permission.FOREGROUND_SERVICE_PHONE_CALL"/>
    <uses-permission android:name="android.permission.FOREGROUND_SERVICE_MICROPHONE"/>
    <uses-permission android:name="android.permission.FOREGROUND_SERVICE_CAMERA"/>
    <uses-permission android:name="android.permission.REQUEST_IGNORE_BATTERY_OPTIMIZATIONS"/>
'''

xml = xml.replace("<application", permissions + "\n    <application", 1)

# Enable showWhenLocked and turnScreenOn on MainActivity so incoming call wakes lock screen
xml = xml.replace(
    'android:name=".MainActivity"',
    'android:name=".MainActivity"\n            android:showWhenLocked="true"\n            android:turnScreenOn="true"'
)

# Register background service foregroundServiceType
service_decl = '''
        <service
            android:name="id.flutter.flutter_background_service.BackgroundService"
            android:foregroundServiceType="phoneCall|microphone|camera"
            android:exported="true" />
'''
xml = xml.replace("</application>", service_decl + "\n    </application>")

with open(manifest_path, "w", encoding="utf-8") as f:
    f.write(xml)

# Update minSdkVersion to 23 in build.gradle / build.gradle.kts
for gradle_file in ["android/app/build.gradle", "android/app/build.gradle.kts"]:
    if os.path.exists(gradle_file):
        with open(gradle_file, "r", encoding="utf-8") as f:
            g = f.read()
        g = re.sub(r"minSdk\s*=?\s*flutter\.minSdkVersion", "minSdk = 23" if gradle_file.endswith(".kts") else "minSdkVersion 23", g)
        g = re.sub(r"minSdkVersion\s+flutter\.minSdkVersion", "minSdkVersion 23", g)
        with open(gradle_file, "w", encoding="utf-8") as f:
            f.write(g)

print("AndroidManifest & Gradle configured successfully.")
