#!/usr/bin/env bash
# lab.sh — шаги занятий 1–2, которые требуют Artifactory в Codespace.
# Все выводы сохраняются в report-logs/<этап>.txt (пароль туда не попадает).
#
# Один раз в новом терминале:
#   read -rsp "Пароль admin Artifactory: " ART_PASSWORD; echo; export ART_PASSWORD
# Затем по порядку:
#   bash scripts/lab.sh lesson1   # jf CLI, pull через Artifactory, деплой (шаги 0.4, 6.3, 7)
#   bash scripts/lab.sh task02    # тег v0.1.0, образ 0.1.0 через Artifactory, curl
#   bash scripts/lab.sh task06    # staging → release, деплой из release
#   bash scripts/lab.sh task07    # версия 0.2.0 (тег v0.2.0), деплой, откат на 0.1.0
#   bash scripts/lab.sh task08    # релизы 1.0.0 и 1.0.1 через staging/release, откат, чек-лист
set -uo pipefail
cd "$(dirname "$0")/.."

OWNER=student-highlander
IMG=pipeline-lab
REG=localhost:8081
GHCR=ghcr.io/$OWNER/$IMG
VIRT=$REG/docker/$OWNER/$IMG
STG=$REG/docker-staging-local/$IMG
REL=$REG/docker-release-local/$IMG
DEPLOY=docker-compose.deploy.yml

# jf CLI без интерактивных вопросов и проверки обновлений
export CI=true JFROG_CLI_AVOID_NEW_VERSION_WARNING=true JFROG_CLI_REPORT_USAGE=false

run() { echo; echo "\$ $*"; "$@" 2>&1 </dev/null; }
must() { run "$@" || { echo; echo "ОШИБКА: команда выше не выполнилась. Дальше не продолжаю."; exit 1; }; }
need_pass() { : "${ART_PASSWORD:?Сначала: read -rsp \"Пароль admin Artifactory: \" ART_PASSWORD; echo; export ART_PASSWORD}"; }

art_login() {
  echo; echo "\$ docker login $REG -u admin --password-stdin"
  echo "$ART_PASSWORD" | docker login "$REG" -u admin --password-stdin 2>&1 | grep -v WARNING
}

jf_setup() {
  if ! command -v jf >/dev/null; then
    echo "Устанавливаю jf CLI..."
    (cd /tmp && curl -fsSL https://getcli.jfrog.io/v2-jf | sh >/dev/null 2>&1 && sudo mv jf /usr/local/bin/)
  fi
  if ! timeout 30 jf rt ping </dev/null >/dev/null 2>&1; then
    echo "Настраиваю подключение jf к Artifactory..."
    timeout 30 jf c rm lab --quiet </dev/null >/dev/null 2>&1
    echo "\$ jf c add lab --url=http://localhost:8082 --user=admin --password=*** --interactive=false"
    timeout 60 jf c add lab --url=http://localhost:8082 --user=admin --password="$ART_PASSWORD" --interactive=false </dev/null 2>&1
    timeout 30 jf c use lab </dev/null >/dev/null 2>&1
  fi
}

set_image() {   # set_image <полный адрес образа>
  sed -i -E "s#^( *image: ).*#\1$1#" "$DEPLOY"
  echo; echo "\$ grep image $DEPLOY"; grep image "$DEPLOY"
}

deploy_check() {
  must docker compose -f "$DEPLOY" up -d
  for i in $(seq 1 30); do curl -fsS localhost:8080/health >/dev/null 2>&1 && break; sleep 1; done
  run docker compose -f "$DEPLOY" ps
  run curl -s localhost:8080/health; echo
  run curl -s localhost:8080; echo
}

wait_image() {  # wait_image <версия> — ждёт, пока CI опубликует образ в GHCR
  echo; echo "Жду, пока GitHub Actions опубликует $GHCR:$1 (до 15 минут)..."
  for i in $(seq 1 45); do
    if docker manifest inspect "$GHCR:$1" >/dev/null 2>&1; then
      echo "Образ $GHCR:$1 опубликован. Жду завершения smoke-джобы..."; sleep 60; return 0
    fi
    sleep 20
  done
  echo "Образ $1 не появился за 15 минут. Проверьте вкладку Actions."; exit 1
}

release_tag() { # release_tag v1.2.3 — ставит тег на текущий коммит и пушит
  git pull -q --rebase --autostash
  if git rev-parse "$1" >/dev/null 2>&1; then echo "Тег $1 уже есть"; else
    run git tag "$1"
    must git push origin "$1"
  fi
  run git log --oneline -1 "$1"
}

promote() {     # promote <версия> — virtual → staging → release (копия)
  must docker pull "$VIRT:$1"
  must docker tag "$VIRT:$1" "$STG:$1"
  must docker push "$STG:$1"
  must jf rt docker-promote "$IMG" docker-staging-local docker-release-local --source-tag="$1" --copy
  run jf rt s "docker-release-local/$IMG/"
}

stage="${1:-}"
[ -n "$stage" ] || { sed -n '2,13p' "$0"; exit 1; }
mkdir -p report-logs
LOG="report-logs/$stage.txt"
exec > >(tee "$LOG") 2>&1
echo "### $stage · $(date '+%Y-%m-%d %H:%M:%S')"

case "$stage" in
lesson1)
  need_pass
  echo "=== Стенд JCR ==="
  run docker compose ps
  echo; echo "\$ curl -s -o /dev/null -w \"HTTP %{http_code}\" http://localhost:8082/router/api/v1/system/health"
  curl -s -o /dev/null -w "HTTP %{http_code}\n" http://localhost:8082/router/api/v1/system/health
  echo; echo "=== Шаг 0.4. jfrog CLI ==="
  jf_setup
  run jf --version
  run timeout 60 jf rt ping
  run jf c show
  echo; echo "=== Шаг 6. Репозитории Artifactory ==="
  echo "\$ curl -s -u admin:*** http://$REG/artifactory/api/repositories"
  curl -s -u "admin:$ART_PASSWORD" "http://$REG/artifactory/api/repositories"; echo
  echo; echo "=== Шаг 6.3. Pull через Artifactory ==="
  art_login
  git pull -q --rebase --autostash
  must docker pull "$VIRT:latest"
  echo; echo "=== Шаг 7. Деплой ==="
  set_image "$VIRT:latest"
  deploy_check
  run git log --oneline -1
  ;;
task02)
  need_pass; art_login
  release_tag v0.1.0
  wait_image 0.1.0
  must docker pull "$VIRT:0.1.0"
  set_image "$VIRT:0.1.0"
  deploy_check
  ;;
task06)
  need_pass; art_login; jf_setup
  echo "=== Образ 0.1.0: staging → release ==="
  promote 0.1.0
  echo; echo "=== Деплой из release ==="
  set_image "$REL:0.1.0"
  deploy_check
  run cat "$DEPLOY"
  ;;
task07)
  need_pass; art_login
  git pull -q --rebase --autostash
  echo "=== Новая версия 0.2.0: новое поле в ответе / ==="
  python3 - <<'PY'
p = "app/app.py"
s = open(p, encoding="utf-8").read()
old = 'return jsonify(service="demo-app", version=APP_VERSION)'
new = 'return jsonify(service="demo-app", version=APP_VERSION, message="новая версия")'
if old in s:
    open(p, "w", encoding="utf-8").write(s.replace(old, new))
PY
  run git diff app/app.py
  git commit -qam "feat: новое поле в ответе /" && git push -q
  release_tag v0.2.0
  wait_image 0.2.0
  echo; echo "=== Деплой 0.2.0 ==="
  set_image "$VIRT:0.2.0"
  must docker pull "$VIRT:0.2.0"
  deploy_check
  echo; echo "=== «Инцидент»: откат на 0.1.0 без пересборки ==="
  set_image "$REL:0.1.0"
  echo; echo "\$ time docker compose -f $DEPLOY up -d"
  { time docker compose -f "$DEPLOY" up -d; } 2>&1
  for i in $(seq 1 30); do curl -fsS localhost:8080/health >/dev/null 2>&1 && break; sleep 1; done
  run curl -s localhost:8080; echo
  ;;
task08)
  need_pass; art_login; jf_setup
  echo "=== 1. Чек-лист репозитория ==="
  git pull -q --rebase --autostash
  run ls .github/workflows
  run cat .trivyignore
  echo; echo "=== 2. Релиз v1.0.0 ==="
  release_tag v1.0.0
  wait_image 1.0.0
  echo; echo "=== 3. 1.0.0: staging → release ==="
  promote 1.0.0
  echo; echo "=== 4. Деплой 1.0.0 из release ==="
  set_image "$REL:1.0.0"
  deploy_check
  echo; echo "=== 5. Новая версия 1.0.1 без ручной сборки ==="
  release_tag v1.0.1
  wait_image 1.0.1
  promote 1.0.1
  set_image "$REL:1.0.1"
  deploy_check
  echo; echo "=== Откат к 1.0.0 ==="
  set_image "$REL:1.0.0"
  echo; echo "\$ time docker compose -f $DEPLOY up -d"
  { time docker compose -f "$DEPLOY" up -d; } 2>&1
  for i in $(seq 1 30); do curl -fsS localhost:8080/health >/dev/null 2>&1 && break; sleep 1; done
  run curl -s localhost:8080; echo
  echo; echo "=== Деплой-файл смотрит в release ==="
  run grep image "$DEPLOY"
  ;;
*)
  echo "Неизвестный этап: $stage"; sed -n '2,13p' "$0"; exit 1;;
esac

echo
echo "Лог сохранён: $LOG"
echo "Отправьте его в репозиторий:"
echo "  git add report-logs $DEPLOY && git commit -m 'logs: $stage' && git push"
