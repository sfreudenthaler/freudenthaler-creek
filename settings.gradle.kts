pluginManagement {
    repositories { google(); mavenCentral(); gradlePluginPortal() }
}
dependencyResolutionManagement {
    repositoriesMode.set(RepositoriesMode.FAIL_ON_PROJECT_REPOS)
    repositories { google(); mavenCentral() }
}
rootProject.name = "freudenthaler-creek"
include(":app")

// ponytail: version floors for libraries Dependabot flagged on 2026-11-18. AGP 9.5.1 (the newest stable) and lint still
// pull them in at vulnerable versions, and Media3 ships Guava in the APK. A floor only raises a version, so an update
// that passes it wins. Drop an entry once `./gradlew buildEnvironment :app:dependencies` shows nothing below it.
val floors = mapOf(
    "org.bouncycastle:bcprov-jdk18on" to "1.85",
    "org.bouncycastle:bcpkix-jdk18on" to "1.85",
    "org.bouncycastle:bcutil-jdk18on" to "1.85", // kept in step with bcprov
    "com.google.guava:guava" to "33.7.2", // keeps the -jre or -android flavour
    "org.bitbucket.b_c:jose4j" to "0.9.6",
    "org.jdom:jdom2" to "2.0.6.1",
    "org.apache.commons:commons-lang3" to "3.18.0",
    "org.apache.httpcomponents:httpclient" to "4.5.14",
)

fun older(a: String, b: String): Boolean {
    val (x, y) = listOf(a, b).map { v -> v.substringBefore('-').split('.').map { it.toIntOrNull() ?: 0 } }
    val d = (0 until maxOf(x.size, y.size)).map { x.getOrElse(it) { 0 } - y.getOrElse(it) { 0 } }.firstOrNull { it != 0 }
    return d != null && d < 0
}

fun Configuration.raiseToFloors() = resolutionStrategy.eachDependency {
    val floor = floors["${requested.group}:${requested.name}"] ?: return@eachDependency
    val v = requested.version ?: return@eachDependency
    if (older(v, floor)) useVersion(if (requested.name == "guava") "$floor-${v.substringAfter('-', "jre")}" else floor)
}

gradle.beforeProject {
    buildscript.configurations.configureEach { raiseToFloors() } // plugins: AGP, Kotlin
    configurations.configureEach { raiseToFloors() } // the app, its tests and lint
}
