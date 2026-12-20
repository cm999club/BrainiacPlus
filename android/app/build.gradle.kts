import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// La chiave di caricamento per Google Play sta fuori dal repository e
// key.properties è ignorato da git (android/.gitignore). Senza il file la
// release resta firmata col debug, così `flutter run --release` funziona;
// scripts/build_android_release.sh si rifiuta di consegnare quella build.
// Vedi docs/superpowers/plans/2026-11-30-store-testing.md.
val keystoreProperties = Properties().apply {
    val file = rootProject.file("key.properties")
    if (file.exists()) FileInputStream(file).use { load(it) }
}
val hasReleaseKey = !keystoreProperties.isEmpty

android {
    namespace = "com.cm999club.brainiac_plus"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
        // Richiesto da flutter_local_notifications: usa API di java.time che
        // su Android vecchi non esistono, e il desugaring le fornisce.
        // Senza, la build fallisce in checkDebugAarMetadata.
        isCoreLibraryDesugaringEnabled = true
    }

    defaultConfig {
        // Application ID for CM999 Club
        applicationId = "com.cm999club.brainiacplus"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (hasReleaseKey) {
            create("release") {
                keyAlias = keystoreProperties.getProperty("keyAlias")
                keyPassword = keystoreProperties.getProperty("keyPassword")
                storeFile = file(keystoreProperties.getProperty("storeFile"))
                storePassword = keystoreProperties.getProperty("storePassword")
            }
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.getByName(if (hasReleaseKey) "release" else "debug")
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

dependencies {
    // La libreria che il desugaring inietta. Va dichiarata qui: abilitare
    // l'opzione senza questa dipendenza fallisce con un errore più oscuro.
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.5")

    // Lo scanner QR è NOSTRO e vive dentro l'app: una sola strada, uguale su
    // ogni dispositivo. Niente Play Services (che su Huawei non esistono e
    // rendevano lo scanner irraggiungibile), niente rimbalzo all'app
    // fotocamera (che scatta foto pensate per le persone, non per i codici).
    //
    // CameraX porta l'anteprima e i frame; ML Kit *bundled* porta il modello
    // dentro l'APK e non chiede niente a Google Play.
    implementation("com.google.mlkit:barcode-scanning:17.3.0")
    implementation("androidx.camera:camera-core:1.4.2")
    implementation("androidx.camera:camera-camera2:1.4.2")
    implementation("androidx.camera:camera-lifecycle:1.4.2")
    implementation("androidx.camera:camera-view:1.4.2")
}

flutter {
    source = "../.."
}
