#!/usr/bin/env bash
set -euo pipefail

ARCH=$(uname -m)
case "$ARCH" in
  x86_64)
    CLI_ARCH="amd64"
    ;;
  aarch64|arm64)
    CLI_ARCH="arm64"
    ;;
  *)
    echo "Unsupported architecture: $ARCH"
    exit 1
    ;;
esac

echo "=== Installing base packages (git, curl, ca-certificates, gnupg) ==="
sudo apt-get update -qq
sudo apt-get install -y -qq git curl ca-certificates gnupg lsb-release

if ! command -v docker >/dev/null 2>&1; then
  echo "=== Installing Docker Engine ==="
  curl -fsSL https://get.docker.com | sudo sh
  sudo usermod -aG docker "$USER" || true
  echo "Note: Log out and back in (or run 'newgrp docker') to run docker without sudo."
else
  echo "Docker is already installed."
fi

echo "=== Installing kubectl ==="
KUBECTL_VERSION=$(curl -L -s https://dl.k8s.io/release/stable.txt)
curl -fsSL "https://dl.k8s.io/release/${KUBECTL_VERSION}/bin/linux/${CLI_ARCH}/kubectl" -o /tmp/kubectl
chmod +x /tmp/kubectl
sudo mv /tmp/kubectl /usr/local/bin/kubectl

echo "=== Installing kind ==="
KIND_LATEST=$(curl -s https://api.github.com/repos/kubernetes-sigs/kind/releases/latest | grep '"tag_name":' | sed -E 's/.*"([^"]+)".*/\1/')
curl -fsSL "https://kind.sigs.k8s.io/dl/${KIND_LATEST}/kind-linux-${CLI_ARCH}" -o /tmp/kind
chmod +x /tmp/kind
sudo mv /tmp/kind /usr/local/bin/kind

echo "=== Installing Helm ==="
curl -fsSL https://raw.githubusercontent.com/helm/helm/main/scripts/get-helm-3 | bash

echo "=== Installing Sigstore Cosign ==="
curl -fsSL "https://github.com/sigstore/cosign/releases/latest/download/cosign-linux-${CLI_ARCH}" -o /tmp/cosign
chmod +x /tmp/cosign
sudo mv /tmp/cosign /usr/local/bin/cosign

echo "=== Installing Argo Rollouts kubectl plugin ==="
curl -fsSL "https://github.com/argoproj/argo-rollouts/releases/latest/download/kubectl-argo-rollouts-linux-${CLI_ARCH}" -o /tmp/kubectl-argo-rollouts
chmod +x /tmp/kubectl-argo-rollouts
sudo mv /tmp/kubectl-argo-rollouts /usr/local/bin/kubectl-argo-rollouts

echo "=== Verifying installed tools ==="
git --version
docker --version || true
kubectl version --client --short 2>/dev/null || kubectl version --client
kind version
helm version --short
cosign version
kubectl argo rollouts version
