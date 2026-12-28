// As tool/check_room.sh does elsewhere: on a full disk libraries are built
// wrongly without a word.
val neededGb = System.getenv("ROOM_NEEDED_GB")?.toLong() ?: 5
val freeGb = minOf(rootDir.usableSpace, File(System.getProperty("java.io.tmpdir")).usableSpace) shr 30
if (freeGb < neededGb) {
    throw GradleException("Only $freeGb GB of the disk are free, and a build needs $neededGb. Make room first.")
}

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

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
