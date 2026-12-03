#!/usr/bin/env bash

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SPEC_DIR="${ROOT_DIR}/.e2engine"
DATA_DIR=""

ACCOUNT_BIN="${ROOT_DIR}/account/bin/account"
PAYMENT_BIN="${ROOT_DIR}/payment-api/bin/payment-api"

ACCOUNT_PID=""
PAYMENT_PID=""

cleanup() {
    if [[ -n "${ACCOUNT_PID}" ]]; then
        kill "${ACCOUNT_PID}" 2>/dev/null || true
        wait "${ACCOUNT_PID}" 2>/dev/null || true
        echo "Stopped account service (PID: ${ACCOUNT_PID})"
    fi

    if [[ -n "${PAYMENT_PID}" ]]; then
        kill "${PAYMENT_PID}" 2>/dev/null || true
        wait "${PAYMENT_PID}" 2>/dev/null || true
        echo "Stopped payment service (PID: ${PAYMENT_PID})"
    fi

    rm -f "${ACCOUNT_BIN}" "${PAYMENT_BIN}"
    if [[ -n "${DATA_DIR}" ]]; then
        rm -rf "${DATA_DIR}"
    fi
}

trap cleanup EXIT

cd "${ROOT_DIR}"

if ! command -v e2engine >/dev/null 2>&1; then
    echo "e2engine is not installed or not available in PATH."
    exit 1
fi

umask 077
DATA_DIR="$(mktemp -d "${ROOT_DIR}/.demo-data.XXXXXX")"
: > "${DATA_DIR}/config.yml"
export E2ENGINE_CONFIG_PATH="${DATA_DIR}/config.yml"
export E2ENGINE_DATA_DIR="${DATA_DIR}"

echo "Building demo services..."

mkdir -p "$(dirname "${ACCOUNT_BIN}")"
mkdir -p "$(dirname "${PAYMENT_BIN}")"

go build -o "${ACCOUNT_BIN}" ./account/cmd/main.go
go build -o "${PAYMENT_BIN}" ./payment-api/cmd/main.go

echo "Starting account service..."
"${ACCOUNT_BIN}" &
ACCOUNT_PID=$!

echo "Starting payment API service..."
ACCOUNT_SERVICE_ADDR=localhost:8082 \
NOTIFICATION_SERVICE_ADDR=localhost:8083 \
FRAUD_SERVICE_URL=http://localhost:8081 \
"${PAYMENT_BIN}" &
PAYMENT_PID=$!

sleep 5

if ! kill -0 "${ACCOUNT_PID}" 2>/dev/null; then
    echo "Account service failed to start."
    exit 1
fi

if ! kill -0 "${PAYMENT_PID}" 2>/dev/null; then
    echo "Payment API failed to start."
    exit 1
fi

echo "Executing E2Engine CLI commands..."

e2engine create env "${SPEC_DIR}/payment-demo.env.yml"

for name in successful-payment fraud-rejection account-rejection; do
    e2engine create test "${SPEC_DIR}/${name}.test.yml"
done

e2engine create ts "${SPEC_DIR}/smoke.ts.yml"

tid="$(e2engine run --host payment-api=localhost --host account=localhost ts smoke payment-demo -q)"
if ! e2engine check tse "${tid}" -q; then
    echo "Test suite failed."
    e2engine get tse "${tid}"
    exit 1
fi

echo "Test suite executions:"
e2engine get testsuiteexecutions

echo "Test executions:"
e2engine get testexecutions

echo "E2E tests passed."
