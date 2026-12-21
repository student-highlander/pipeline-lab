#!/usr/bin/env bash
# lesson1-check.sh — шаги 0.4, 6.3 и 7 занятия 1: jf CLI, pull через Artifactory, деплой.
# Запуск (из корня репозитория, после мастера JCR и создания docker-ghcr/docker):
#   read -rsp "Пароль admin Artifactory: " ART_PASSWORD; echo; export ART_PASSWORD
#   bash scripts/lesson1-check.sh
# Вывод сохраняется в report-logs/lesson1.txt (пароль в него не попадает).
set -uo pipefail
: "${ART_PASSWORD:?Сначала задайте ART_PASSWORD (см. комментарий в начале файла)}"
cd "$(dirname "$0")/.."
mkdir -p report-logs
LOG=report-logs/lesson1.txt
run() { echo; echo "\$ $*"; "$@" 2>&1; }

{
echo "=== Стенд JCR ==="
run docker compose ps
echo; echo "\$ curl -s -o /dev/null -w \"HTTP %{http_code}\" http://localhost:8082/router/api/v1/system/health"
curl -s -o /dev/null -w "HTTP %{http_code}\n" http://localhost:8082/router/api/v1/system/health

echo; echo "=== Шаг 0.4. jfrog CLI ==="
if ! command -v jf >/dev/null; then
  (cd /tmp && curl -fsSL https://getcli.jfrog.io/v2-jf | sh >/dev/null && sudo mv jf /usr/local/bin/)
fi
run jf --version
jf c rm lab --quiet >/dev/null 2>&1
echo; echo "\$ jf c add lab --url=http://localhost:8082 --user=admin --password=*** --interactive=false"
jf c add lab --url=http://localhost:8082 --user=admin --password="$ART_PASSWORD" --interactive=false 2>&1
jf c use lab >/dev/null 2>&1
run jf rt ping
run jf c show

echo; echo "=== Шаг 6.3. Pull через Artifactory ==="
echo "\$ docker login localhost:8081 -u admin --password-stdin"
echo "$ART_PASSWORD" | docker login localhost:8081 -u admin --password-stdin 2>&1 | grep -v WARNING
run docker pull localhost:8081/docker/student-highlander/pipeline-lab:latest
echo; echo "\$ curl -s -u admin:*** http://localhost:8081/artifactory/api/repositories"
curl -s -u "admin:$ART_PASSWORD" http://localhost:8081/artifactory/api/repositories

echo; echo "=== Шаг 7. Деплой ==="
run cat docker-compose.deploy.yml
run docker compose -f docker-compose.deploy.yml up -d
for i in $(seq 1 20); do curl -fsS localhost:8080/health >/dev/null 2>&1 && break; sleep 1; done
run docker compose -f docker-compose.deploy.yml ps
run curl -s localhost:8080/health
echo
run curl -s localhost:8080
echo
run git log --oneline -1
} | tee "$LOG"

echo
echo "Готово. Отправьте лог в репозиторий:"
echo "  git add report-logs && git commit -m 'logs: занятие 1' && git push"
