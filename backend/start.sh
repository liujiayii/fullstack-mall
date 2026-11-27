#!/usr/bin/env bash
set -euo pipefail

# 根据脚本位置定位项目，支持从仓库根目录或 backend 目录启动。
backend_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
repo_dir="$(cd -- "$backend_dir/.." && pwd)"
cd -- "$backend_dir"

fail() {
    printf '启动失败：%s\n' "$*" >&2
    exit 1
}

# 复用 mise 已安装的 Java 21；未安装 mise 时使用 JAVA_HOME 或 PATH。
if command -v mise >/dev/null 2>&1 && java_home="$(mise where java@21 2>/dev/null)"; then
    export JAVA_HOME="$java_home"
fi
if [[ -n "${JAVA_HOME:-}" ]]; then
    if command -v cygpath >/dev/null 2>&1; then
        export JAVA_HOME="$(cygpath -u "$JAVA_HOME")"
    fi
    export PATH="$JAVA_HOME/bin:$PATH"
fi

command -v java >/dev/null 2>&1 || fail '找不到 Java，请安装 JDK 21 并配置 JAVA_HOME。'
java_version="$(java -version 2>&1)"
if [[ ! "$java_version" =~ \"([0-9]+) ]] || (( BASH_REMATCH[1] < 21 )); then
    fail '当前 Java 版本低于 21，请安装 JDK 21 并配置 JAVA_HOME，或通过 mise 安装 java@21。'
fi
for required_command in mvn docker; do
    command -v "$required_command" >/dev/null 2>&1 || fail "找不到 $required_command，请先安装并加入 PATH。"
done

# .env 已被 Git 忽略；兼容 Windows 编辑器保存的 CRLF 换行。
env_file="$backend_dir/.env"
if [[ -f "$env_file" ]]; then
    set -a
    source <(sed 's/\r$//' "$env_file")
    set +a
fi

# 只在没有密钥时生成一次，并保存到本机；后续启动继续使用同一个密钥。
if [[ -z "${JWT_SECRET:-}" ]]; then
    command -v openssl >/dev/null 2>&1 || fail '找不到 openssl，请使用 Git Bash，或在 backend/.env 中配置 JWT_SECRET。'
    jwt_secret="$(openssl rand -base64 32)"
    (umask 077; printf '\n# 本地 JWT 密钥，由 start.sh 自动生成。\nJWT_SECRET=%s\n' "$jwt_secret" >> "$env_file")
    export JWT_SECRET="$jwt_secret"
    printf '已生成本地 JWT 密钥并保存到 backend/.env。\n'
fi

# up 可重复执行，--wait 会等待现有健康检查通过后再启动后端。
printf '正在启动并等待 MySQL、Redis 就绪……\n'
docker compose -f "$repo_dir/docker-compose.dev.yml" up -d --wait mysql redis \
    || fail 'Docker 依赖启动失败，请确认 Docker Desktop 已启动，并检查上面的容器报错。'

# 每次启动都编译最新代码；开发启动跳过测试，测试仍可单独执行 mvn test。
printf '正在编译后端……\n'
mvn -DskipTests package

# 将参数转交 Spring Boot，例如 bash backend/start.sh --server.port=8081。
printf '正在启动后端，按 Ctrl+C 停止服务。\n'
exec java -jar "$backend_dir/service/target/fullstack-mall-service-0.0.1-SNAPSHOT.jar" "$@"
