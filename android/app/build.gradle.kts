plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
}

val keystore = providers.environmentVariable("ANDROID_KEYSTORE").orNull?.takeIf { it.isNotEmpty() }

android {
    namespace = "io.github.npv2k1.screenhub"
    compileSdk = 36

    defaultConfig {
        applicationId = "io.github.npv2k1.screenhub"
        minSdk = 26
        targetSdk = 36
        versionCode = providers.environmentVariable("VERSION_CODE").getOrElse("1").toInt()
        versionName = providers.environmentVariable("VERSION").getOrElse("0.0.0")
    }

    signingConfigs {
        if (keystore != null) {
            create("release") {
                storeFile = file(keystore)
                storePassword = System.getenv("ANDROID_KEYSTORE_PASSWORD")
                keyAlias = System.getenv("ANDROID_KEY_ALIAS")
                keyPassword = System.getenv("ANDROID_KEYSTORE_PASSWORD")
            }
        }
    }

    buildTypes {
        release {
            isMinifyEnabled = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"))
            // Without a keystore the APK still installs, but not over one signed with another key.
            signingConfig = signingConfigs.getByName(if (keystore != null) "release" else "debug")
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    lint {
        warningsAsErrors = true
        // New releases of tools must not break the build.
        disable += setOf("AndroidGradlePluginVersion", "GradleDependency", "NewerVersionAvailable", "OldTargetApi")
    }

    testOptions.unitTests.all {
        it.inputs.file(rootDir.resolve("../protocol/vectors.txt"))
        it.systemProperty("vectors", rootDir.resolve("../protocol/vectors.txt").path)
    }
}

kotlin {
    compilerOptions {
        allWarningsAsErrors = true
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

dependencies {
    implementation("com.google.zxing:core:3.5.4")
    testImplementation("junit:junit:4.13.2")
}
