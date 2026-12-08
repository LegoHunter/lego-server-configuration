#!/bin/bash
# Short status report. Run from this folder. BASELINE = folder written by k3s-baseline.sh.
B="${BASELINE:-./baseline}"
A="kubectl --context lcms-admin"
echo "etcd: $($A get --raw '/readyz?verbose' 2>/dev/null | grep -E 'etcd|readyz check' | tr '\n' ' ')"
echo "nodes: $(kubectl get nodes --no-headers | awk '{print $1":"$2":"$5}' | sed 's/rasppi5-//; s/+k3s.//' | tr '\n' ' ')"
echo "not-ready pods: $(kubectl get pods -A --no-headers | awk '{split($3,a,"/"); if ($4!="Completed" && (a[1]!=a[2] || $4!="Running")) print $1"/"$2"("$3" "$4")"}' | tr '\n' ' ')"
echo "LBs changed: $(kubectl get svc -A --no-headers | awk '$3=="LoadBalancer"{print $1,$2,$5}' | sort | diff - "$B/lbs.txt" >/dev/null && echo no || echo YES)  crds=$(kubectl get crd --no-headers | wc -l) ingressroutes=$(kubectl get ingressroutes.traefik.io -A --no-headers | wc -l)"
for c in redpanda-dev redpanda-prod; do echo "$c: $(kubectl -n $c get pods --no-headers | grep -c '2/2')/3 brokers ready, CR Healthy=$(kubectl -n $c get redpanda $c -o jsonpath='{.status.conditions[?(@.type=="Healthy")].status}')"; done
echo "urls: $(for u in https://console.redpanda.prod.internal.legohunter.io https://console.redpanda.dev.internal.legohunter.io https://api.silo.dev.internal.legohunter.io/minio/health/live; do curl -sS -m 12 -o /dev/null -w '%{http_code} ' $u 2>&1; done)  vip-leader=$(kubectl -n kube-system get lease plndr-cp-lock -o jsonpath='{.spec.holderIdentity}')"
