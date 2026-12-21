#!/usr/bin/env bash
# diag.sh — почему Artifactory не отдаёт образ из GHCR. Вывод: report-logs/diag.txt
set -uo pipefail
cd "$(dirname "$0")/.."
: "${ART_PASSWORD:?Сначала: read -rsp \"Пароль admin Artifactory: \" ART_PASSWORD; echo; export ART_PASSWORD}"
mkdir -p report-logs
exec > >(tee report-logs/diag.txt) 2>&1
P="$ART_PASSWORD"; IMG=student-highlander/pipeline-lab; TAG=0.1.0
ACC='application/vnd.oci.image.index.v1+json,application/vnd.docker.distribution.manifest.list.v2+json,application/vnd.docker.distribution.manifest.v2+json,application/vnd.oci.image.manifest.v1+json'

echo "== 1. Пакет в GHCR публичный? (запрос без логина) =="
T=$(curl -s "https://ghcr.io/token?scope=repository:$IMG:pull" | python3 -c 'import sys,json;print(json.load(sys.stdin).get("token",""))' 2>/dev/null)
curl -s -o /tmp/tags.json -w "anonymous tags/list: HTTP %{http_code}\n" -H "Authorization: Bearer $T" "https://ghcr.io/v2/$IMG/tags/list"
head -c 400 /tmp/tags.json; echo

echo; echo "== 2. Настройки remote docker-ghcr (без пароля) =="
curl -s -u "admin:$P" http://localhost:8081/artifactory/api/repositories/docker-ghcr \
 | python3 -c 'import sys,json
d=json.load(sys.stdin)
for k in ["key","rclass","packageType","url","username","enableTokenAuthentication","offline","blackedOut","missedRetrievalCachePeriodSecs","externalDependenciesEnabled","dockerApiVersion"]:
    print(k,"=",d.get(k))' 2>&1
echo "== 2b. Настройки virtual docker =="
curl -s -u "admin:$P" http://localhost:8081/artifactory/api/repositories/docker \
 | python3 -c 'import sys,json
d=json.load(sys.stdin)
for k in ["key","rclass","packageType","repositories","defaultDeploymentRepo"]:
    print(k,"=",d.get(k))' 2>&1

echo; echo "== 3. Манифест $TAG через API Artifactory =="
for repo in docker-ghcr docker; do
  curl -s -u "admin:$P" -H "Accept: $ACC" -o /tmp/m.json -w "$repo: HTTP %{http_code}\n" \
    "http://localhost:8081/artifactory/api/docker/$repo/v2/$IMG/manifests/$TAG"
  head -c 300 /tmp/m.json; echo
done

echo; echo "== 4. Как ходит docker: /v2 на портах 8081 и 8082 =="
for port in 8081 8082; do
  curl -s -u "admin:$P" -H "Accept: $ACC" -o /tmp/v.json -w "port $port /v2/docker/...: HTTP %{http_code}\n" \
    "http://localhost:$port/v2/docker/$IMG/manifests/$TAG"
  head -c 200 /tmp/v.json; echo
done

echo; echo "== 5. Логи Artifactory про ghcr/pipeline-lab =="
docker exec artifactory sh -c 'grep -hiE "ghcr|pipeline-lab" /opt/jfrog/artifactory/var/log/artifactory-service.log | tail -30' 2>&1
echo "--- request log ---"
docker exec artifactory sh -c 'grep -h "pipeline-lab" /opt/jfrog/artifactory/var/log/artifactory-request.log | tail -15' 2>&1
echo; echo "Готово: report-logs/diag.txt"
