// Deploys main to the Windows service on this server. GitHub builds the exe
// (.github/workflows/windows-build.yml); this job downloads and installs it.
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
        stage('Download and deploy') {
            // Never deploy a pull request or another branch.
            when {
                expression { env.GIT_BRANCH in ['main', 'origin/main'] }
            }
            steps {
                // A GitHub token as the password; see deploy/windows/README.md.
                withCredentials([usernamePassword(credentialsId: 'github-talking-hub',
                        usernameVariable: 'GITHUB_USER', passwordVariable: 'GITHUB_TOKEN')]) {
                    powershell '.\\deploy\\windows\\download.ps1 -Commit $env:GIT_COMMIT -Output build\\new-api.exe'
                }
                powershell '.\\deploy\\windows\\deploy.ps1 -ExePath build\\new-api.exe'
            }
        }
    }
}
