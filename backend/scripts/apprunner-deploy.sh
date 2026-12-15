#!/usr/bin/env bash
# Crea il servizio App Runner del proxy, oppure lo aggiorna se esiste già (per esempio dopo aver
# aggiunto il segreto di Azure Speech). Prerequisiti creati il 15/12/2026: repository ECR
# wt-english-learn con l'immagine :latest, ruoli wt-english-learn-apprunner-ecr e
# wt-english-learn-apprunner-instance, segreto wt-english-learn/app-token.
# Segreti letti da Secrets Manager: wt-english-learn/anthropic-api-key (obbligatorio) e
# wt-english-learn/azure-speech-key (facoltativo: senza, niente pronuncia né voce neurale).
# Dopo aver cambiato solo il VALORE di un segreto basta un nuovo deploy:
#   aws apprunner start-deployment --service-arn <arn>
set -euo pipefail
export AWS_PAGER="" AWS_DEFAULT_REGION="${AWS_DEFAULT_REGION:-eu-west-1}"
AZURE_REGION="${AZURE_SPEECH_REGION:-westeurope}"
ACC=$(aws sts get-caller-identity --query Account --output text)
arn() { aws secretsmanager describe-secret --secret-id "$1" --query ARN --output text 2>/dev/null || true; }
ANTHROPIC=$(arn wt-english-learn/anthropic-api-key)
TOKEN=$(arn wt-english-learn/app-token)
AZURE=$(arn wt-english-learn/azure-speech-key)
[ -n "$ANTHROPIC" ] || { echo "Manca il segreto wt-english-learn/anthropic-api-key" >&2; exit 1; }
SECRETS="\"ANTHROPIC_API_KEY\":\"$ANTHROPIC\",\"APP_TOKEN\":\"$TOKEN\""
VARS="\"NODE_ENV\":\"production\""
if [ -n "$AZURE" ]; then
  SECRETS="$SECRETS,\"AZURE_SPEECH_KEY\":\"$AZURE\""
  VARS="$VARS,\"AZURE_SPEECH_REGION\":\"$AZURE_REGION\""
else
  echo "Senza wt-english-learn/azure-speech-key: il servizio gira senza Azure Speech." >&2
fi
SOURCE="{\"AuthenticationConfiguration\":{\"AccessRoleArn\":\"arn:aws:iam::$ACC:role/wt-english-learn-apprunner-ecr\"},\"AutoDeploymentsEnabled\":true,\"ImageRepository\":{\"ImageIdentifier\":\"$ACC.dkr.ecr.$AWS_DEFAULT_REGION.amazonaws.com/wt-english-learn:latest\",\"ImageRepositoryType\":\"ECR\",\"ImageConfiguration\":{\"Port\":\"8080\",\"RuntimeEnvironmentVariables\":{$VARS},\"RuntimeEnvironmentSecrets\":{$SECRETS}}}}"
INSTANCE="{\"Cpu\":\"0.25 vCPU\",\"Memory\":\"0.5 GB\",\"InstanceRoleArn\":\"arn:aws:iam::$ACC:role/wt-english-learn-apprunner-instance\"}"
EXISTING=$(aws apprunner list-services --query "ServiceSummaryList[?ServiceName=='wt-english-learn'].ServiceArn" --output text)
if [ -n "$EXISTING" ]; then
  aws apprunner update-service --service-arn "$EXISTING" --source-configuration "$SOURCE" \
    --instance-configuration "$INSTANCE" --query 'Service.[ServiceUrl,Status]' --output text
else
  aws apprunner create-service --service-name wt-english-learn --source-configuration "$SOURCE" \
    --instance-configuration "$INSTANCE" \
    --health-check-configuration '{"Protocol":"HTTP","Path":"/health","Interval":10,"Timeout":5,"HealthyThreshold":1,"UnhealthyThreshold":5}' \
    --query 'Service.[ServiceUrl,Status]' --output text
fi
