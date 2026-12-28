pipeline {
  agent any

  options {
    timestamps()
    disableConcurrentBuilds()
    buildDiscarder(logRotator(numToKeepStr: '20'))
  }

  parameters {
    string(name: 'VERSION', defaultValue: '', description: 'Semver patch tag to build. Leave empty to auto-generate 1.0.<build+100>.')
    booleanParam(name: 'PROMOTE_TO_PROD', defaultValue: true, description: 'Promote to prod after staging passes.')
    booleanParam(name: 'FORCE_FAILURE', defaultValue: false, description: 'Break the staging test on purpose to demonstrate rollback.')
  }

  environment {
    REGISTRY_USER = 'oronoto'
    BACKEND_IMAGE = 'oronoto/gitops-backend'
    FRONTEND_IMAGE = 'oronoto/gitops-frontend'
    GIT_REPO = 'gitea.kood.tech/ruubenkangur/gitops-galaxy.git'
    ARGOCD_SERVER = 'argocd-server.argocd.svc.cluster.local'
    INGRESS = 'ingress-nginx-controller.ingress-nginx.svc.cluster.local'
    MINIKUBE_IP = '192.168.49.2'
  }

  stages {

    stage('Init') {
      steps {
        script {
          env.VERSION = params.VERSION?.trim() ? params.VERSION.trim() : "1.0.${env.BUILD_NUMBER.toInteger() + 100}"
          currentBuild.displayName = "#${env.BUILD_NUMBER} - ${env.VERSION}"
        }
        sh 'git config --global --add safe.directory "$WORKSPACE"'
        sh 'echo "Building version $VERSION"'
      }
    }

    stage('Build') {
      steps {
        sh '''
          DOCKER_BUILDKIT=0 docker build -t ${BACKEND_IMAGE}:${VERSION} ./app/backend
          DOCKER_BUILDKIT=0 docker build -t ${FRONTEND_IMAGE}:${VERSION} ./app/frontend
        '''
      }
    }

    stage('Scan') {
      steps {
        sh '''
          trivy image --scanners vuln --severity HIGH,CRITICAL --no-progress --exit-code 0 ${BACKEND_IMAGE}:${VERSION} || true
          trivy image --scanners vuln --severity HIGH,CRITICAL --no-progress --exit-code 0 ${FRONTEND_IMAGE}:${VERSION} || true
        '''
      }
    }

    stage('Push') {
      steps {
        withCredentials([usernamePassword(credentialsId: 'dockerhub-creds', usernameVariable: 'DH_USER', passwordVariable: 'DH_PASS')]) {
          sh '''
            echo "$DH_PASS" | docker login -u "$DH_USER" --password-stdin
            docker push ${BACKEND_IMAGE}:${VERSION}
            docker push ${FRONTEND_IMAGE}:${VERSION}
            docker logout
          '''
        }
      }
    }

    stage('Dev') {
      steps {
        sh '''
          echo "Waiting for ArgoCD Image Updater to roll ${VERSION} into dev"
          DEPLOY=galaxy-dev-gitops-galaxy-backend
          FOUND=0
          for i in $(seq 1 40); do
            CUR=$(kubectl get deployment $DEPLOY -n dev -o jsonpath='{.spec.template.spec.containers[0].image}' 2>/dev/null || echo none)
            echo "  attempt $i: $CUR"
            case "$CUR" in
              *:${VERSION}) FOUND=1; break ;;
            esac
            sleep 10
          done
          if [ "$FOUND" != "1" ]; then
            echo "dev never reached ${VERSION} - check the Image Updater logs"
            exit 1
          fi
          echo "dev is running ${VERSION}"
        '''
        withCredentials([string(credentialsId: 'argocd-token', variable: 'ARGOCD_AUTH_TOKEN')]) {
          sh '''
            argocd app wait galaxy-dev --sync --health --timeout 300 \
              --server ${ARGOCD_SERVER} --plaintext --grpc-web
          '''
        }
        sh '''
          curl -sf -H "Host: dev.${MINIKUBE_IP}.nip.io" http://${INGRESS}/api/info > /dev/null
          echo "dev smoke test passed"
        '''
      }
    }

    stage('Promote to staging') {
      steps {
        withCredentials([usernamePassword(credentialsId: 'gitea-creds', usernameVariable: 'GIT_USER', passwordVariable: 'GIT_TOKEN')]) {
          sh '''
            git config user.email "jenkins@gitops-galaxy.local"
            git config user.name "jenkins"
            git fetch "https://${GIT_USER}:${GIT_TOKEN}@${GIT_REPO}" main
            git checkout -B main FETCH_HEAD

            sed -i "s|^\\( *tag: \\).*|\\1\\"${VERSION}\\"|" environments/staging/values.yaml

            git add environments/staging/values.yaml
            git commit -m "ci: promote ${VERSION} to staging (build ${BUILD_NUMBER})"
            git push "https://${GIT_USER}:${GIT_TOKEN}@${GIT_REPO}" main
          '''
        }
      }
    }

    stage('Verify staging') {
      steps {
        withCredentials([string(credentialsId: 'argocd-token', variable: 'ARGOCD_AUTH_TOKEN')]) {
          sh '''
            argocd app sync galaxy-staging --server ${ARGOCD_SERVER} --plaintext --grpc-web
            argocd app wait galaxy-staging --sync --health --timeout 300 \
              --server ${ARGOCD_SERVER} --plaintext --grpc-web
          '''
        }
        sh '''
          if [ "${FORCE_FAILURE}" = "true" ]; then
            echo "FORCE_FAILURE is set - failing the staging verification on purpose"
            exit 1
          fi
          curl -sf -H "Host: staging.${MINIKUBE_IP}.nip.io" http://${INGRESS}/api/info > /dev/null
          curl -sf -H "Host: staging.${MINIKUBE_IP}.nip.io" http://${INGRESS}/ > /dev/null
          echo "staging verification passed"
        '''
      }
    }

    stage('Promote to prod') {
      when { expression { return params.PROMOTE_TO_PROD } }
      steps {
        withCredentials([usernamePassword(credentialsId: 'gitea-creds', usernameVariable: 'GIT_USER', passwordVariable: 'GIT_TOKEN')]) {
          sh '''
            git fetch "https://${GIT_USER}:${GIT_TOKEN}@${GIT_REPO}" main
            git checkout -B main FETCH_HEAD

            sed -i "s|^\\( *tag: \\).*|\\1\\"${VERSION}\\"|" environments/prod/values.yaml

            git add environments/prod/values.yaml
            git commit -m "ci: promote ${VERSION} to prod (build ${BUILD_NUMBER})"
            git push "https://${GIT_USER}:${GIT_TOKEN}@${GIT_REPO}" main
          '''
        }
      }
    }

    stage('Verify prod') {
      when { expression { return params.PROMOTE_TO_PROD } }
      steps {
        withCredentials([string(credentialsId: 'argocd-token', variable: 'ARGOCD_AUTH_TOKEN')]) {
          sh '''
            argocd app sync galaxy-prod --server ${ARGOCD_SERVER} --plaintext --grpc-web
            argocd app wait galaxy-prod --sync --health --timeout 300 \
              --server ${ARGOCD_SERVER} --plaintext --grpc-web
          '''
        }
        sh '''
          curl -sf -H "Host: prod.${MINIKUBE_IP}.nip.io" http://${INGRESS}/api/info > /dev/null
          echo "prod verification passed"
        '''
      }
    }
  }

  post {
    failure {
      withCredentials([
        usernamePassword(credentialsId: 'gitea-creds', usernameVariable: 'GIT_USER', passwordVariable: 'GIT_TOKEN'),
        string(credentialsId: 'argocd-token', variable: 'ARGOCD_AUTH_TOKEN')
      ]) {
        sh '''
          echo "Pipeline failed - rolling back promotion commits made by this build"
          git fetch "https://${GIT_USER}:${GIT_TOKEN}@${GIT_REPO}" main
          git checkout -B main FETCH_HEAD

          REVERTED=0
          for SHA in $(git log --format=%H -20 --grep "build ${BUILD_NUMBER})"); do
            git revert --no-edit "$SHA" && REVERTED=1
          done

          if [ "$REVERTED" = "1" ]; then
            git push "https://${GIT_USER}:${GIT_TOKEN}@${GIT_REPO}" main
            argocd app sync galaxy-staging --server ${ARGOCD_SERVER} --plaintext --grpc-web || true
            argocd app sync galaxy-prod --server ${ARGOCD_SERVER} --plaintext --grpc-web || true
            argocd app wait galaxy-staging --sync --health --timeout 300 --server ${ARGOCD_SERVER} --plaintext --grpc-web || true
            argocd app wait galaxy-prod --sync --health --timeout 300 --server ${ARGOCD_SERVER} --plaintext --grpc-web || true
            echo "Rollback complete - environments restored to the previous tag"
          else
            echo "No promotion commits from this build to revert"
          fi
        '''
      }
    }
    success {
      echo "Pipeline succeeded - ${env.VERSION} is live in dev, staging and prod"
    }
    always {
      sh 'docker image prune -f --filter "until=24h" || true'
    }
  }
}