import java.util.Properties
import java.io.FileInputStream

val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
if (keystorePropertiesFile.exists()) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
}

val localProperties = Properties()
val localPropertiesFile = rootProject.file("local.properties")
if (localPropertiesFile.exists()) {
    localProperties.load(FileInputStream(localPropertiesFile))
}

val blockedMapsKeys = setOf(
    "AIzaSyGaonBazaarVillageMapsKeyMinapurMuzaffarpur",
    "AIzaSyBqHZrBX7WMEw2vt5COVwfK7a4lZpGapMc"
)
val googleMapsApiKey: String = listOf(
    System.getenv("GOOGLE_MAPS_RUNNER_API_KEY"),
    System.getenv("GOOGLE_MAPS_ANDROID_API_KEY"),
    System.getenv("GOOGLE_MAPS_API_KEY"),
    localProperties.getProperty("GOOGLE_MAPS_RUNNER_API_KEY"),
    localProperties.getProperty("GOOGLE_MAPS_ANDROID_API_KEY"),
    localProperties.getProperty("GOOGLE_MAPS_API_KEY")
).firstOrNull { !it.isNullOrBlank() }?.trim().orEmpty().let { raw ->
    if (raw in blockedMapsKeys) "" else raw
}

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.gaonbazaar.runner.runner"
    compileSdk = 36

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    signingConfigs {
        create("release") {
            val keyPasswordProp = keystoreProperties.getProperty("keyPassword")
            val keyAliasProp = keystoreProperties.getProperty("keyAlias")
            val storeFilePath = keystoreProperties.getProperty("storeFile")
            val storePasswordProp = keystoreProperties.getProperty("storePassword")

            if (keyPasswordProp != null && keyAliasProp != null && storeFilePath != null && storePasswordProp != null) {
                val resolvedStoreFile = rootProject.file(storeFilePath)
                if (resolvedStoreFile.exists()) {
                    keyAlias = keyAliasProp
                    keyPassword = keyPasswordProp
                    storeFile = resolvedStoreFile
                    storePassword = storePasswordProp
                } else {
                    throw GradleException("Release keystore file not found at: ${resolvedStoreFile.absolutePath}")
                }
            } else {
                throw GradleException("Release signing properties missing in key.properties (storeFile, storePassword, keyAlias, keyPassword required). Debug signing fallback is strictly disabled.")
            }
        }
    }

    defaultConfig {
        applicationId = "com.gaonbazaar.runner"
        minSdk = 24
        targetSdk = 36
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        resourceConfigurations.addAll(listOf("en", "hi"))
        manifestPlaceholders["GOOGLE_MAPS_API_KEY"] = googleMapsApiKey
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.getByName("release")
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro"
            )
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}
