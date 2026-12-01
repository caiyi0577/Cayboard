pluginManagement {
    repositories {
        google()
        mavenCentral()
        gradlePluginPortal()
    }
}

rootProject.name = "CayboardIosResources"
rootProject.buildFileName = "../ios-resources-root.gradle.kts"

include(":app")
project(":app").projectDir = file("../app")
project(":app").buildFileName = "ios-resources.gradle.kts"
