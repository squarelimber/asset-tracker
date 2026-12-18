import org.gradle.api.artifacts.dsl.RepositoryHandler
import org.gradle.api.artifacts.repositories.MavenArtifactRepository
import java.net.URI

// CI-only Gradle init script that routes Maven Central requests through
// Google's official GCS mirror first to avoid shared-IP HTTP 429 rate limits
// on GitHub-hosted runners, keeping Maven Central as a last-resort fallback.
val gcsMirrorName = "GCSMavenCentral"
val gcsMirrorUrl = "https://maven-central.storage-download.googleapis.com/maven2/"
val fallbackName = "MavenCentralFallback"
val mavenCentralUrl = "https://repo.maven.apache.org/maven2/"

fun isMavenCentral(repo: MavenArtifactRepository): Boolean {
    if (repo.name == fallbackName) return false
    val host = repo.url?.host?.lowercase() ?: return false
    return host == "repo.maven.apache.org" || host == "repo1.maven.org"
}

fun rewriteMavenCentral(repos: RepositoryHandler, onRewritten: () -> Unit = {}) {
    repos.all {
        if (this is MavenArtifactRepository && isMavenCentral(this)) {
            setUrl(gcsMirrorUrl)
            onRewritten()
        }
    }
}

fun appendFallback(repos: RepositoryHandler) {
    if (repos.findByName(fallbackName) == null) {
        repos.maven {
            name = fallbackName
            url = URI(mavenCentralUrl)
        }
    }
}

beforeSettings {
    pluginManagement {
        repositories {
            // Put Google Maven and Google's GCS Maven Central mirror ahead of
            // Gradle Plugin Portal so both root settings and included builds
            // (such as Flutter's flutter_tools/gradle) resolve Kotlin/Maven
            // plugin artifacts without hitting repo.maven.apache.org.
            google()
            maven {
                name = gcsMirrorName
                url = URI(gcsMirrorUrl)
            }
            gradlePluginPortal()
            maven {
                name = fallbackName
                url = URI(mavenCentralUrl)
            }
            rewriteMavenCentral(this)
        }
    }

    dependencyResolutionManagement {
        repositories {
            // Rewrite declared Maven Central repos (e.g. flutter_tools/gradle
            // with FAIL_ON_PROJECT_REPOS) without adding settings repos to
            // builds that declare project-level repositories.
            rewriteMavenCentral(this)
        }
    }
}

allprojects {
    var buildscriptRewritten = false
    rewriteMavenCentral(buildscript.repositories) { buildscriptRewritten = true }

    var projectRepoRewritten = false
    rewriteMavenCentral(repositories) { projectRepoRewritten = true }

    afterEvaluate {
        if (buildscriptRewritten) {
            appendFallback(buildscript.repositories)
        }
        if (projectRepoRewritten) {
            appendFallback(repositories)
        }
    }
}
