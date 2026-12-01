#!/bin/bash
set -euo pipefail

PROJECT="${PROJECT:-$(gcloud config get-value project 2>/dev/null)}"
REGION="us-central1"
ZONE="us-central1-a"
BUCKET_NAME="cs528-pagerank-eddielu-1790373540"
SA_NAME="hw9-web-sa"
SA_EMAIL="$SA_NAME@$PROJECT.iam.gserviceaccount.com"
KSA="hw9-ksa"
REPO="hw9-repo"
IMAGE="$REGION-docker.pkg.dev/$PROJECT/$REPO/hw9-web:v1"
CLUSTER="hw9-cluster"

echo "Project: $PROJECT"
gcloud config set project "$PROJECT" >/dev/null
PROJECT_NUMBER=$(gcloud projects describe "$PROJECT" --format='value(projectNumber)')

gcloud services enable compute.googleapis.com container.googleapis.com \
  artifactregistry.googleapis.com cloudbuild.googleapis.com \
  logging.googleapis.com iam.googleapis.com

if ! gcloud iam service-accounts describe "$SA_EMAIL" >/dev/null 2>&1; then
  gcloud iam service-accounts create "$SA_NAME" --display-name="HW9 web server"
  sleep 15
fi
gcloud storage buckets add-iam-policy-binding "gs://$BUCKET_NAME" \
  --member="serviceAccount:$SA_EMAIL" --role="roles/storage.objectViewer" >/dev/null
gcloud projects add-iam-policy-binding "$PROJECT" \
  --member="serviceAccount:$SA_EMAIL" --role="roles/logging.logWriter" \
  --condition=None >/dev/null
gcloud projects add-iam-policy-binding "$PROJECT" \
  --member="serviceAccount:$PROJECT_NUMBER-compute@developer.gserviceaccount.com" \
  --role="roles/cloudbuild.builds.builder" --condition=None >/dev/null

gcloud artifacts repositories create "$REPO" \
  --repository-format=docker --location="$REGION"
gcloud builds submit --tag "$IMAGE" .

gcloud compute instances create hw9-service2 \
  --zone="$ZONE" --machine-type=e2-micro \
  --image-family=debian-12 --image-project=debian-cloud \
  --tags=hw9-service2 \
  --metadata-from-file=startup-script=startup-service2.sh
SERVICE2_IP=$(gcloud compute instances describe hw9-service2 --zone="$ZONE" \
  --format='value(networkInterfaces[0].networkIP)')
SERVICE2_URL="http://$SERVICE2_IP:8080/banned-alert"
echo "Service 2 URL: $SERVICE2_URL"

gcloud compute instances create hw9-client \
  --zone="$ZONE" --machine-type=e2-micro \
  --image-family=ubuntu-2404-lts-amd64 --image-project=ubuntu-os-cloud

gcloud container clusters create-auto "$CLUSTER" --region="$REGION"
gcloud container clusters get-credentials "$CLUSTER" --region="$REGION"

POD_CIDR=$(gcloud container clusters describe "$CLUSTER" --region="$REGION" \
  --format='value(clusterIpv4Cidr)')
gcloud compute firewall-rules create hw9-allow-pods-to-service2 \
  --network=default --direction=INGRESS --action=ALLOW --rules=tcp:8080 \
  --source-ranges="$POD_CIDR,10.128.0.0/9" --target-tags=hw9-service2

gcloud iam service-accounts add-iam-policy-binding "$SA_EMAIL" \
  --role=roles/iam.workloadIdentityUser \
  --member="serviceAccount:$PROJECT.svc.id.goog[default/$KSA]" >/dev/null
kubectl create serviceaccount "$KSA" --dry-run=client -o yaml | kubectl apply -f -
kubectl annotate serviceaccount "$KSA" --overwrite \
  "iam.gke.io/gcp-service-account=$SA_EMAIL"

kubectl create deployment hw9-web --image="$IMAGE" --port=8080 --replicas=2 \
    --dry-run=client -o yaml \
  | kubectl set serviceaccount --local --dry-run=client -f - "$KSA" -o yaml \
  | kubectl set resources --local --dry-run=client -f - \
      --requests=cpu=250m,memory=512Mi -o yaml \
  | kubectl set env --local --dry-run=client -f - -o yaml \
      "SERVICE_2_URL=$SERVICE2_URL" "BUCKET_NAME=$BUCKET_NAME" \
  | kubectl apply -f -

kubectl expose deployment hw9-web --type=LoadBalancer --port=80 --target-port=8080

kubectl rollout status deployment/hw9-web --timeout=10m

echo "Waiting for the load balancer IP..."
LB_IP=""
for _ in $(seq 1 60); do
  LB_IP=$(kubectl get service hw9-web -o jsonpath='{.status.loadBalancer.ingress[0].ip}')
  [ -n "$LB_IP" ] && break
  sleep 10
done

kubectl get deployments,pods,services -o wide
echo
echo "Web server IP: $LB_IP"
echo "Try: curl -i http://$LB_IP/files/0.html | head -8"
