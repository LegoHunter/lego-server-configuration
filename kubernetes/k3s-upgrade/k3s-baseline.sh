#!/bin/bash
# usage: k3s-baseline.sh [folder]   Saves what k3s-check.sh and the final comparison need.
# Keep the folder outside the repository.
B="${1:-./baseline}"; mkdir -p "$B"
kubectl get nodes -o wide > "$B/nodes.txt"
kubectl get pods -A -o wide --no-headers | awk '{print $1,$2,$3,$4,$8}' | sort > "$B/pods.txt"
kubectl get svc -A --no-headers | awk '$3=="LoadBalancer"{print $1,$2,$5}' | sort > "$B/lbs.txt"
kubectl get pvc -A --no-headers | awk '{print $1,$2,$3,$5}' | sort > "$B/pvcs.txt"
kubectl get crd --no-headers | awk '{print $1}' | sort > "$B/crds.txt"
kubectl get ingressroutes.traefik.io -A --no-headers | awk '{print $1,$2}' | sort > "$B/ingressroutes.txt"
kubectl get sts,deploy,ds -A --no-headers | awk '{print $1,$2,$3}' | sort > "$B/workloads.txt"
wc -l "$B"/*.txt
