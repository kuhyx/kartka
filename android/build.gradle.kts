allprojects {
    repositories {
        google()
        mavenCentral()
        // QuickJs for the extensions (android/app) is published only here.
        maven("https://jitpack.io") {
            content { includeGroup("com.github.zhanghai.quickjs-java") }
        }
    }
}

val newBuildDir: Directory =
    rootProject.layout.buildDirectory
        .dir("../../build")
        .get()
rootProject.layout.buildDirectory.value(newBuildDir)

subprojects {
    val newSubprojectBuildDir: Directory = newBuildDir.dir(project.name)
    project.layout.buildDirectory.value(newSubprojectBuildDir)
}
subprojects {
    project.evaluationDependsOn(":app")
}

// flutter_js 0.8.7 still applies the Kotlin Gradle Plugin with jvmTarget 1.8
// while its Java tasks target 11, which Kotlin 2.x rejects as inconsistent.
// Align its Kotlin tasks on its Java target (11); other plugins are fine.
subprojects {
    if (project.name == "flutter_js") {
        tasks.withType<org.jetbrains.kotlin.gradle.tasks.KotlinCompile>().configureEach {
            compilerOptions.jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_11)
        }
    }
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
