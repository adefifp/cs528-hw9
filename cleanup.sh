#!/bin/bash

PROJECT="${PROJECT:-$(gcloud config get-value project 2>/dev/null)}"
REGION="us-central1"
ZONE="us-central1-a"

kubectl delete service hw9-web --ignore-not-found
gcloud container clusters delete hw9-cluster --region="$REGION" --quiet
gcloud compute instances delete hw9-service2 hw9-client --zone="$ZONE" --quiet
gcloud compute firewall-rules delete hw9-allow-pods-to-service2 --quiet
gcloud artifacts repositories delete hw9-repo --location="$REGION" --quiet

echo "Cleanup done in $PROJECT. The hw9-web-sa service account was kept."
