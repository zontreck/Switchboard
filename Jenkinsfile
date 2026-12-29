// Signing for Apple (tools/macos-*.sh): the mac agent runs as a logged-in user
// whose keychain has the team's "Developer ID Application", "Developer ID
// Installer" and "Apple Distribution" certificates, and notarytool credentials
// saved as "ci-notary". Its Xcode is signed in to the team's Apple account.
//
// Mac artifacts:
//   Switchboard.dmg                    signed and notarized, and so is the app in it
//   switchboard-macos-installer.pkg    the same app, put into Applications
//   switchboard-macos-app-store.pkg    to upload with Transporter
//
//   switchboardbot-macos-*.pkg         the Discord bot, signed and notarized
//
// Atlantis: when every stage worked, the Linux app and both installers are
// uploaded as the product "switchboard", and the Discord bot's as the product
// "switchboardbot". Both have to exist there. Installed bots update themselves
// from what is published, for which "switchboardbot" has to be one of the
// CDN_OPEN_PRODUCTS of Atlantis. Those in Docker use the image instead.
//   master   the version in pubspec.yaml, in the channel "release", published.
//            What is published can't be replaced: raise the version for new files
//   develop  that version with "-dev", in the channel "dev", for staff only.
//            Every build replaces the one before
//
// Docker images, in git.zontreck.com/packages:
//   switchboard     the Discord bot
//   switchboardd    the API server
// Both have the tag "latest" from master, and "dev" from develop. No other
// branch makes any.
//
// The upload uses the "Secret text" credential "atlantis-cdn-token", the same as the
// other projects. Its access token needs "Upload builds" for both products.

pipeline {
    agent none

    options {
        buildDiscarder(logRotator(numToKeepStr: '5'))
    }

    parameters {
        booleanParam(name: 'SKIP_WINDOWS', defaultValue: false,
            description: 'Leave out the Windows app, for when the windows agent is offline.')
        booleanParam(name: 'KEEP_UNPUBLISHED', defaultValue: false,
            description: 'Only upload this version when building master, and publish it later in Atlantis under Products. Otherwise everyone is offered it at once.')
    }

    stages {
        // All at once. What comes after each other within a branch has to.
        stage("Build") {
            parallel {
                stage("Docker") {
                    when {
                        anyOf {
                            branch "develop"
                            branch "master"
                        }
                    }

                    stages {
                        stage ("Generate Build Information") {
                            agent {
                                label "flutter"
                            }

                            steps {
                                script {
                                    sh '''
                                    #!/bin/bash
                    
                                    git checkout "$BRANCH_NAME"
                                    dart run cli/generate_build_inf.dart
                                    '''
                                }
                            }
                            post {
                                always {
                                    stash(includes: "**/lib/dart/sbproj.dart", name: "sbproj")

                                    cleanWs()
                                }
                            }
                        }

                        stage ("Build Docker") {
                            agent {
                                label "dockermain"
                            }

                            steps {
                                unstash "sbproj"
                                script {
                                    sh '''
                                    #!/bin/bash
                    
                                    git checkout "$BRANCH_NAME"

                                    case "$BRANCH_NAME" in
                                        master) tag=latest ;;
                                        develop) tag=dev ;;
                                        *) echo "There is no image for $BRANCH_NAME"; exit 1 ;;
                                    esac

                                    # Only a tool for building, so one is enough.
                                    if [ "$tag" = dev ]; then
                                        docker build --pull -t git.zontreck.com/packages/switchboard:builder docker/build-helper
                                        docker push git.zontreck.com/packages/switchboard:builder
                                    fi

                                    # The bot updates itself from the tag it is told here.
                                    docker build --pull --build-arg IMAGE_TAG="$tag" -t "git.zontreck.com/packages/switchboard:$tag" "$(pwd)"
                                    docker push "git.zontreck.com/packages/switchboard:$tag"

                                    docker build --pull -t "git.zontreck.com/packages/switchboardd:$tag" switchboardd/
                                    docker push "git.zontreck.com/packages/switchboardd:$tag"

                                    # Only what is old, so that the next build can reuse this one's layers.
                                    docker system prune -f --filter until=168h
                                    '''
                                }
                            }

                            post {
                                always {
                                    cleanWs()
                                }
                            }
                        }
                    }
                }

                stage ("Build Linux") {
                    agent {
                        label 'linux'
                    }

                    steps {
                        script {
                            sh '''
                            #!/bin/bash
                    
                            git checkout "$BRANCH_NAME"

                            flutter pub get
                            dart run cli/generate_build_inf.dart

                            cd switchboardd
                            dart pub get
                            dart pub publish -f || true
                            cd ..

                            chmod +x localbuild.sh
                            ./localbuild.sh tools linux web
                            '''
                        }
                        stash name: "linux", includes: "outputs/linux.tgz"
                    }

                    post {
                        always {
                            archiveArtifacts artifacts: "outputs/*"
                            cleanWs()
                        }
                    }
                }

                stage ("Build Android") {
                    agent {
                        label 'linux'
                    }

                    tools {
                        // Android's lint needs Java 21
                        jdk 'jdk21'
                    }

                    steps {
                        script {
                            sh '''
                            #!/bin/bash
                    
                            git checkout "$BRANCH_NAME"

                            chmod +x localbuild.sh
                            RELEASE=1 ./localbuild.sh android
                            '''
                        }
                    }

                    post {
                        always {
                            archiveArtifacts artifacts: "outputs/*"
                            cleanWs()
                        }
                    }
                }

                stage("Apple") {
                    // Both clear Xcode's DerivedData on the same Mac.
                    stages {
                        stage("Build MacOS") {
                            agent {
                                label "mac"
                            }

                            environment {
                                MACOS_SIGNING = "required"
                                MACOS_NOTARIZE = "true"
                            }

                            steps {
                                script {
                                    // "#!" only counts on the very first line; otherwise Jenkins runs this with sh, which can't read .zshrc.
                                    sh '''#!/bin/zsh
                                    source ~/.zshrc
                                    set -ex

                                    git checkout "$BRANCH_NAME"

                                    flutter clean

                                    rm -rf ~/Library/Developer/Xcode/DerivedData/*(N)

                                    while ! flutter pub get; do sleep 1; done
                    

                                    flutter doctor
                                    dart run cli/generate_build_inf.dart
                                    flutter build macos

                                    tools/macos-sign.sh build/macos/Build/Products/Release/Switchboard.app macos/Runner/Release.entitlements
                                    tools/macos-dmg.sh
                                    tools/macos-installer.sh
                                    mv build/macos-installer/switchboard-macos-installer.pkg .
                                    '''

                                    // Flutter can be set to build only for Apple silicon, and
                                    // Intel Macs can't run that.
                                    def archs = sh(returnStdout: true, script:
                                        'lipo -archs build/macos/Build/Products/Release/Switchboard.app/Contents/MacOS/Switchboard').trim()
                                    stash name: "macos", includes: "switchboard-macos-installer.pkg"
                                    env.MACOS_PLATFORMS = archs.contains("x86_64") ? "macos-arm64,macos-x64" : "macos-arm64"

                                    // The scripts go on without Apple's ticket when Apple is too slow.
                                    if (sh(returnStatus: true, script: '''
                                            xcrun stapler validate build/macos/Build/Products/Release/Switchboard.app &&
                                            xcrun stapler validate Switchboard.dmg &&
                                            xcrun stapler validate switchboard-macos-installer.pkg
                                            ''') != 0) {
                                        unstable("The Mac app is signed, but Apple had not finished notarizing it, so nothing is uploaded to Atlantis.")
                                    }

                                    // Last, because it builds the app again.
                                    sh '''#!/bin/zsh
                                    source ~/.zshrc
                                    set -ex

                                    tools/macos-app-store.sh
                                    mv build/macos-store/Switchboard.pkg switchboard-macos-app-store.pkg
                                    '''
                                }
                            }

                            post {
                                always {
                                    archiveArtifacts artifacts: "*.dmg, *.pkg", allowEmptyArchive: true

                                    cleanWs()
                                }
                            }
                        }

                        stage("Build iOS") {
                            agent {
                                label "mac"
                            }

                            steps {
                                script {
                                    // "#!" only counts on the very first line; otherwise Jenkins runs this with sh, which can't read .zshrc.
                                    sh '''#!/bin/zsh
                                    source ~/.zshrc
                                    set -ex

                                    git checkout "$BRANCH_NAME"

                                    flutter clean

                                    rm -rf ~/Library/Developer/Xcode/DerivedData/*(N)
                    
                                    while ! flutter pub get; do sleep 1; done

                                    flutter doctor
                                    dart run cli/generate_build_inf.dart
                                    flutter build ios
                                    flutter build ipa

                                    cd build/ios/iphoneos
                                    tar -cvf ../../../switchboard-ios.app.tgz Runner.app
                                    cd ../../../
                                    mv build/ios/ipa/switchboard.ipa .
                                    '''
                                }
                            }

                            post {
                                always {
                                    archiveArtifacts artifacts: "*.tgz"
                                    archiveArtifacts artifacts: "*.ipa"

                                    cleanWs()
                                }
                            }
                        }
                    }
                }

                stage("Build Windows") {
                    // Checked before an agent is requested, so the build doesn't wait
                    // for an offline windows node.
                    when {
                        beforeAgent true
                        expression { !params.SKIP_WINDOWS }
                    }
                    agent {
                        label "windows"
                    }

                    steps {
                        bat "git checkout %BRANCH_NAME%"
                        bat "flutter pub get"
                        bat "dart run cli/generate_build_inf.dart"
                        bat "flutter build windows"
                        // Not the powershell step, which takes anything written to
                        // stderr for a failure.
                        bat "powershell -NoProfile -ExecutionPolicy Bypass -File tools\\windows-installer.ps1"
                        bat "move /y build\\windows-installer\\switchboard-windows-setup.exe ."
                        archiveArtifacts artifacts: "switchboard-windows-setup.exe"
                        stash name: "windows", includes: "switchboard-windows-setup.exe"
                        script {
                            // As tools/windows-installer.ps1 chooses.
                            env.WINDOWS_PLATFORM = fileExists("build/windows/x64/runner/Release") ? "windows-x64" : "windows-arm64"
                        }
                    }

                    post {
                        always {
                            cleanWs()
                        }
                    }
                }

                stage("Bot") {
                    // One program for each system, all built on Linux. Only the installers need the system itself.
                    stages {
                        stage("Build Bot") {
                            agent {
                                label "linux"
                            }

                            steps {
                                sh '''
                                    git checkout "$BRANCH_NAME"
                                    flutter pub get
                                    dart run cli/generate_build_inf.dart
                                    bash tools/bot-build.sh
                                '''
                                // pubspec.yaml has the build number now.
                                stash name: "bot", includes: "outputs/bot/**, pubspec.yaml"
                                stash name: "bot-linux", includes: "outputs/bot/*.tar.gz"
                                archiveArtifacts artifacts: "outputs/bot/*.tar.gz"
                            }

                            post {
                                always {
                                    cleanWs()
                                }
                            }
                        }

                        stage("Bot for MacOS") {
                            agent {
                                label "mac"
                            }

                            environment {
                                MACOS_SIGNING = "required"
                                MACOS_NOTARIZE = "true"
                            }

                            steps {
                                unstash "bot"
                                sh "bash tools/bot-macos.sh"
                                script {
                                    // The script goes on without Apple's ticket when Apple is too slow.
                                    if (sh(returnStatus: true, script: '''
                                            xcrun stapler validate outputs/bot/switchboardbot-macos-arm64.pkg &&
                                            xcrun stapler validate outputs/bot/switchboardbot-macos-x64.pkg
                                            ''') != 0) {
                                        unstable("The bot for Macs is signed, but Apple had not finished notarizing it, so nothing is uploaded to Atlantis.")
                                    }
                                }
                                stash name: "bot-macos", includes: "outputs/bot/*.pkg"
                            }

                            post {
                                always {
                                    archiveArtifacts artifacts: "outputs/bot/*.pkg", allowEmptyArchive: true
                                    cleanWs()
                                }
                            }
                        }

                        stage("Bot for Windows") {
                            when {
                                beforeAgent true
                                expression { !params.SKIP_WINDOWS }
                            }
                            agent {
                                label "windows"
                            }

                            steps {
                                unstash "bot"
                                bat "powershell -NoProfile -ExecutionPolicy Bypass -File tools\\windows-installer.ps1 -Bot"
                                bat "move /y build\\windows-installer\\switchboardbot-windows-setup.exe ."
                                archiveArtifacts artifacts: "switchboardbot-windows-setup.exe"
                                stash name: "bot-windows", includes: "switchboardbot-windows-setup.exe"
                            }

                            post {
                                always {
                                    cleanWs()
                                }
                            }
                        }
                    }
                }
            }
        }

        stage("Upload to Atlantis") {
            when {
                beforeAgent true
                anyOf {
                    branch "develop"
                    branch "master"
                }
                // Unstable when the Mac app isn't notarized.
                expression { currentBuild.currentResult == "SUCCESS" }
            }
            agent {
                label "linux"
            }

            environment {
                ATLANTIS_TOKEN = credentials("atlantis-cdn-token")
                SKIP_PUBLISHED = "true"
                PUBLISH = "${env.BRANCH_NAME == 'master' && !params.KEEP_UNPUBLISHED}"
            }

            steps {
                unstash "linux"
                unstash "macos"
                unstash "bot-linux"
                unstash "bot-macos"
                script {
                    if (env.WINDOWS_PLATFORM) { unstash "windows" }
                    if (!params.SKIP_WINDOWS) { unstash "bot-windows" }
                }
                sh '''
                    set -eu
                    version="$(sed -n 's/^version: *\\([0-9.]*\\).*/\\1/p' pubspec.yaml)"
                    # What CHANGELOG.md says about this version.
                    awk -v v="$version" '/^# / { split($2, name, "+"); on = (name[1] == v); next } on' CHANGELOG.md > release-notes.md
                    export CHANGELOG=release-notes.md CHANNEL=release
                    if [ "$BRANCH_NAME" != master ]; then
                        version="$version-dev"
                        CHANNEL=dev
                    fi

                    mv outputs/linux.tgz switchboard-linux.tar.gz
                    set -- linux-x64=switchboard-linux.tar.gz "$MACOS_PLATFORMS=switchboard-macos-installer.pkg"
                    if [ -n "${WINDOWS_PLATFORM:-}" ]; then
                        set -- "$@" "$WINDOWS_PLATFORM=switchboard-windows-setup.exe"
                    fi
                    bash tools/upload-to-atlantis.sh switchboard "$version" "$@"

                    set -- linux-x64=outputs/bot/switchboardbot-linux.tar.gz \\
                        macos-arm64=outputs/bot/switchboardbot-macos-arm64.pkg \\
                        macos-x64=outputs/bot/switchboardbot-macos-x64.pkg
                    if [ -f switchboardbot-windows-setup.exe ]; then
                        set -- "$@" windows-x64=switchboardbot-windows-setup.exe
                    fi
                    bash tools/upload-to-atlantis.sh switchboardbot "$version" "$@"
                '''
            }

            post {
                always {
                    cleanWs()
                }
            }
        }
    }
}
