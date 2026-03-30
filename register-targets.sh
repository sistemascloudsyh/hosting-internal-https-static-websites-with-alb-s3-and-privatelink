#!/bin/bash
# Script para registrar las IPs del VPC Endpoint en el Target Group del ALB.
# Ejecutar DESPUÉS del despliegue del stack CloudFormation.
#
# Uso: ./register-targets.sh <stack-name> <region>

set -euo pipefail

STACK_NAME="${1:-internal-static-website}"
REGION="${2:-us-east-1}"

echo "==> Obteniendo outputs del stack: $STACK_NAME"

VPCE_ID=$(aws cloudformation describe-stacks \
  --stack-name "$STACK_NAME" \
  --region "$REGION" \
  --query "Stacks[0].Outputs[?OutputKey=='VpcEndpointId'].OutputValue" \
  --output text)

TG_ARN=$(aws cloudformation describe-stacks \
  --stack-name "$STACK_NAME" \
  --region "$REGION" \
  --query "Stacks[0].Outputs[?OutputKey=='TargetGroupArn'].OutputValue" \
  --output text)

echo "==> VPC Endpoint ID: $VPCE_ID"
echo "==> Target Group ARN: $TG_ARN"

echo "==> Obteniendo IPs del VPC Endpoint..."
VPCE_IPS=$(aws ec2 describe-network-interfaces \
  --region "$REGION" \
  --filters "Name=vpc-endpoint-id,Values=$VPCE_ID" \
  --query "NetworkInterfaces[*].PrivateIpAddress" \
  --output text)

echo "==> IPs encontradas: $VPCE_IPS"

TARGETS=""
for IP in $VPCE_IPS; do
  TARGETS="$TARGETS Id=$IP,Port=443"
done

echo "==> Registrando targets en el Target Group..."
# shellcheck disable=SC2086
aws elbv2 register-targets \
  --region "$REGION" \
  --target-group-arn "$TG_ARN" \
  --targets $TARGETS

echo "==> Targets registrados exitosamente."
