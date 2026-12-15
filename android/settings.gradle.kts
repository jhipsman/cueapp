pluginManagement {
    repositories {
        google()
        // Google's mirror of Maven Central first: Maven Central answers CI
        // with 429 Too Many Requests often enough to fail builds.
        maven("https://maven-central.storage-download.googleapis.com/maven2/")
        mavenCentral()
        gradlePluginPortal()
    }
}
dependencyResolutionManagement {
    repositoriesMode.set(RepositoriesMode.FAIL_ON_PROJECT_REPOS)
    repositories {
        google()
        // Google's mirror of Maven Central first: Maven Central answers CI
        // with 429 Too Many Requests often enough to fail builds.
        maven("https://maven-central.storage-download.googleapis.com/maven2/")
        mavenCentral()
    }
}
rootProject.name = "CueTV"
include(":app")
