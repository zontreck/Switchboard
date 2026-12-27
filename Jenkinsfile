pipeline {
    agent any

    options {
        buildDiscarder(logRotator(numToKeepStr: '5'))
    }

    stages {
        stage("Clean") {
            agent {
                label 'linux'
            }

            steps {
                script {
                    sh '''
                    '''
                }
            }

            post {
                always {
                    cleanWs()
                }
            }
        }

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
            when {
                branch "develop" // The switchboard bot will always be built from the develop branch. This is to ensure that the bot can communicate with both databases. 
            }
            agent {
                label "dockermain"
            }

            steps {
                unstash "sbproj"
                script {
                    sh '''
                    #!/bin/bash
                    
                    git checkout "$BRANCH_NAME"

                    docker system prune -a -f

                    docker build -t git.zontreck.com/packages/switchboard:builder docker/build-helper
                    docker push git.zontreck.com/packages/switchboard:builder

                    docker build -t git.zontreck.com/packages/switchboard:latest "$(pwd)"
                    docker push git.zontreck.com/packages/switchboard:latest

                    docker build -t git.zontreck.com/packages/switchboard:server switchboardd/
                    docker push git.zontreck.com/packages/switchboard:server

                    '''
                }
            }

            post {
                always {
                    cleanWs()
                }
            }
        }
        
        stage ("Build Linux") {
            agent {
                label 'linux'
            }

            tools {
                jdk 'jdk17'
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
                    RELEASE=1 ./localbuild.sh || true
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
/*
        stage ("Build Windows") {
            agent {
                label "windows"
            }

            steps {
                bat "flutter pub get"
                bat "dart run cli/generate_build_inf.dart"
                bat "flutter build windows"
                bat "mkdir outputs"
                dir ("build/windows/x64/runner/Release") {
                    bat "tar -cvf ../../../../../outputs/windows.tgz ."
                }

                bat "dart compile exe -o outputs/dlocto.exe cli/backupOctocon.dart"

                dir("bot") {
                    bat "dotnet build -c Release"
                    dir("Main/bin/Release/net10.0") {
                        bat "tar -cvf ../../../../../outputs/proxybot-win-x64.tgz ."
                    }
                }
            }

            post {
                always {
                    archiveArtifacts artifacts: "outputs/*"
                    cleanWs()
                }
            }
        }
        */

        stage("Build MacOS") {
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
                    flutter build macos
                    
                    cd build/macos/Build/Products/Release/
                    tar -cvf ../../../../../switchboard-macos.app.tgz switchboard.app
                    cd ../../../../../

                    cd installers/macos
                    appdmg config.json "Switchboard.dmg"
                    mv "Switchboard.dmg" ../../
                    cd ../..
                    '''
                }
            }

            post {
                always {
                    archiveArtifacts artifacts: "*.tgz"
                    archiveArtifacts artifacts: "*.dmg"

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