allprojects {
    repositories {
        google()
        mavenCentral()
        maven { url = uri("https://maven.mappls.com/repository/mappls/") }
    }
    configurations.all {
        resolutionStrategy.dependencySubstitution {
            // AGP 9 rejects duplicate manifest namespaces; `com.razorpay:customui`
            // is an empty wrapper with `package="com.razorpay"` colliding with
            // `com.razorpay:core`. Substituting `customui-core` provides the full
            // Custom UI SDK under `com.razorpay.customui.lib`.
            substitute(module("com.razorpay:customui"))
                .using(module("com.razorpay:customui-core:3.10.21"))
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
    afterEvaluate {
        if (project.name == "razorpay_flutter_customui") {
            project.extensions.findByType(com.android.build.gradle.LibraryExtension::class.java)?.apply {
                compileSdk = 36
            }
        }
    }
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
