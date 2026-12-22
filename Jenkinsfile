// Builds main and deploys it to the Windows service on this server.
// Setup: deploy/windows/README.md
pipeline {
    // The node must be the Windows server that runs the gateway.
    agent any
    options {
        disableConcurrentBuilds()
        timeout(time: 60, unit: 'MINUTES')
        buildDiscarder(logRotator(numToKeepStr: '30'))
    }
    triggers {
        pollSCM('H/2 * * * *')
    }
    stages {
        stage('Build') {
            steps {
                powershell '.\\deploy\\windows\\build.ps1 -Output build\\new-api.exe'
            }
        }
        stage('Deploy') {
            // Never deploy a pull request or another branch.
            when {
                expression { env.GIT_BRANCH in ['main', 'origin/main'] }
            }
            steps {
                powershell '.\\deploy\\windows\\deploy.ps1 -ExePath build\\new-api.exe'
            }
        }
    }
}
