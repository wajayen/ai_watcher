allprojects {
    repositories {
        google()
        mavenCentral()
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
allprojects {
    pluginManager.withPlugin("com.android.library") {
        val androidExtension = extensions.findByName("android") ?: return@withPlugin
        val targetMethod = androidExtension.javaClass.methods.firstOrNull {
            (it.name == "compileSdkVersion" || it.name == "compileSdk") &&
                it.parameterCount == 1 && it.parameterTypes[0] == Int::class.javaPrimitiveType
        } ?: return@withPlugin
        targetMethod.invoke(androidExtension, 35)
    }
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}


