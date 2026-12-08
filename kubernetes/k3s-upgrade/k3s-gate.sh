#!/bin/bash
# Health gate between nodes. Waits until every pod is ready and both Redpanda clusters report
# healthy twice, 20 s apart. Exits 1 on timeout. Failed one-off job pods (status Error) are ignored.
# The Redpanda admin password is piped to rpk and never printed. Needs the lcms-admin context.
bad() { kubectl get pods -A --no-headers 2>/dev/null | awk '{split($3,a,"/"); if ($4!="Completed" && $4!="Error" && (a[1]!=a[2] || $4!="Running")) print $1"/"$2"("$3" "$4")"}'; }
end=$((SECONDS+600)); until [ -z "$(bad)" ] || [ $SECONDS -gt $end ]; do sleep 10; done
[ -z "$(bad)" ] || { echo "GATE FAILED pods: $(bad | tr '\n' ' ')"; exit 1; }
rp() { n=$1; K="kubectl --context lcms-admin -n $n"; $K get secret redpanda-users -o jsonpath='{.data.admin_password}' | base64 -d | $K exec -i $n-0 -c redpanda -- bash -c 'IFS= read -r RPK_PASS; export RPK_PASS; rpk cluster health -X user=admin -X sasl.mechanism=SCRAM-SHA-512 2>&1 | grep -E "^Healthy:" | awk "{print \$2}"' 2>/dev/null; }
stable() { [ "$(rp $1)" = true ] && sleep 20 && [ "$(rp $1)" = true ]; }
for c in redpanda-dev redpanda-prod; do end=$((SECONDS+420)); ok=0; until [ $SECONDS -gt $end ]; do if stable $c; then ok=1; break; fi; sleep 10; done; [ $ok = 1 ] || { echo "GATE FAILED $c not healthy"; exit 1; }; done
[ -z "$(bad)" ] || { echo "GATE FAILED pods after redpanda check: $(bad | tr '
' ' ')"; exit 1; }
echo "$(date -u +%T) gate ok: all pods ready, redpanda-dev and redpanda-prod healthy"
