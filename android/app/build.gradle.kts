import java.util.Properties
import java.io.FileInputStream

plugins {
    id("com.android.application")
    id("kotlin-android")
    id("dev.flutter.flutter-gradle-plugin")
}

// ✅ НАСТРОЙКА ПОДПИСИ: Безопасная загрузка с проверкой типов
val keystorePropertiesFile = rootProject.file("key.properties")
val keystoreProperties = Properties().apply {
    if (keystorePropertiesFile.exists()) {
        load(FileInputStream(keystorePropertiesFile))
    }
}

android {
    namespace = "com.tvoymagazine.tvoe_video"
    
    // ✅ ФИКС 1: Поднимаем до 36 (требование file_picker 10.3.3 и lifecycle)
    compileSdk = 36 
    
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.tvoymagazine.tvoe_video"
        minSdk = 24
        targetSdk = 34
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    // ✅ КОНФИГУРАЦИЯ ПОДПИСИ RELEASE
    signingConfigs {
        create("release") {
            keyAlias = keystoreProperties.getProperty("keyAlias", "")
            keyPassword = keystoreProperties.getProperty("keyPassword", "")
            storeFile = file(keystoreProperties.getProperty("storeFile", ""))
            storePassword = keystoreProperties.getProperty("storePassword", "")
        }
    }

    // ✅ ФИКС 2: Современный синтаксис packaging (вместо устаревшего packagingOptions)
    packaging {
        jniLibs {
            useLegacyPackaging = true
            pickFirsts += listOf(
                "lib/armeabi-v7a/libc++_shared.so",
                "lib/arm64-v8a/libc++_shared.so",
                "lib/x86/libc++_shared.so",
                "lib/x86_64/libc++_shared.so"
            )
        }
    }

    buildTypes {
        release {
            // ✅ ФИКС 3: Отключаем R8 для FFmpeg и VideoEncoder
            isMinifyEnabled = false
            isShrinkResources = false
            
            // ✅ ВКЛЮЧАЕМ РЕЛИЗНУЮ ПОДПИСЬ
            signingConfig = signingConfigs.getByName("release")
        }
    }

    // ✅ ФИКС 4: Split-per-ABI
    splits {
        abi {
            isEnable = true
            reset()
            include("armeabi-v7a", "arm64-v8a", "x86_64")
            isUniversalApk = true
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17)
    }
}

flutter {
    source = "../.."
}

// ✅ ФИКС 5: Отключаем превращение предупреждений Java в ошибки
tasks.withType<JavaCompile> {
    options.compilerArgs.add("-Xlint:-options")
}