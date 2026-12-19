# ADR 0018: Pod identity on k3s, and the assistant's access to Bedrock

- Status: Accepted, not yet run on AWS
- Date: 2026-12-19
- Related: ADR 0009 (single-node k3s, IMDSv2 hop limit 1), ADR 0016 (dispatcher), app ADR 0017 (front desk assistant)

## Context

The front desk assistant runs inside the API pod and calls a Claude model on Amazon
Bedrock. Pods have no AWS credentials, on purpose: the node requires IMDSv2 with a hop
limit of 1, so a pod cannot reach the instance role (verified in ADR 0009). The worker
and the dispatcher work around this by running on the host, which means they hold the
whole node role. That is the gap the threat model records for both.

Moving the API to the host is not an option: it is the workload that Argo CD manages
and scales. Long-lived access keys in a Kubernetes Secret would break the project rule
of no stored cloud credentials.

## Decision

**Self-hosted IAM roles for service accounts.** Kubernetes signs service account tokens.
If the token issuer is a public URL that serves the discovery document and the public
keys, STS can check a token and hand out a role, exactly as on EKS.

- `modules/pod-identity` creates a bucket `clinicflow-dev-oidc-<account>` and an IAM
  OIDC provider for `https://<bucket>.s3.us-east-1.amazonaws.com`, with the
  `sts.amazonaws.com` audience only.
- The bucket blocks ACLs. Its policy makes exactly two objects public,
  `.well-known/openid-configuration` and `openid/v1/jwks`, and denies plain HTTP.
- Before k3s first starts, the bootstrap writes `/etc/rancher/k3s/config.yaml` with
  `service-account-issuer` and `service-account-jwks-uri` set to the bucket.
- Terraform writes the discovery document itself: it depends only on the issuer URL.
  It must exist before the OIDC provider, because IAM fetches it when the provider is
  created. (The first apply failed with `InvalidInput` when only the node wrote it,
  since no node had booted yet.) Terraform also writes an empty key set, which it never
  overwrites afterwards.
- Once k3s is ready, the node checks that its API server uses the expected issuer,
  uploads its public keys, and reads both documents back through the public URL. The
  node role may `s3:PutObject` on the key set and nothing else in the bucket. It retries
  for up to five minutes, because that permission is created alongside the node.
- **The signing key never leaves the node.** k3s creates it at first start and it dies
  with the node. Every session builds a new node, so every session publishes new keys.
  Tokens from an old node stop working, which is the behaviour we want.

**One role, one service account, one model.** `modules/assistant-access` creates
`clinicflow-dev-api`:

- Trust: only `system:serviceaccount:clinicflow-dev:clinicflow-api`, audience
  `sts.amazonaws.com`. No other pod and no other namespace can assume it.
- Permissions: `bedrock:InvokeModel` (which also covers Converse) on one cross-region
  inference profile, `us.anthropic.claude-sonnet-5`. The profile routes each call to the
  model in us-east-1, us-east-2 or us-west-2, so the role may invoke
  `anthropic.claude-sonnet-5` in those Regions, but only when the call comes through
  that profile (`bedrock:InferenceProfileArn`).
- No AWS Marketplace permissions. The first call to an Anthropic model subscribes the
  account through Marketplace, and Anthropic asks for a one-time use-case form. Both are
  done once, by an administrator, in the Bedrock console. The pod's role never needs them.

**Pod side (gitops).** The `aws-dev` overlay adds the `clinicflow-api` service account
(no automounted API token, and the ECR pull secret, which the bootstrap otherwise only
attaches to `default`), a projected token with audience `sts.amazonaws.com`, and the
standard `AWS_ROLE_ARN` and `AWS_WEB_IDENTITY_TOKEN_FILE` variables. k3s has no
mutating webhook to inject these, so they are written out. boto3 picks them up without
any code change.

**Cost guard.** Anthropic models are billed through AWS Marketplace, so a budget
filtered on the Amazon Bedrock service would not see the spend. The account-wide budget
(bootstrap) does. On top of it, a CloudWatch alarm on `AWS/Bedrock` `OutputTokenCount`
for this profile fires above 50,000 output tokens in an hour and notifies the existing
alerts topic. The app also caps each message at 6 model calls of 1,024 output tokens.

**Migrations.** The bootstrap's migration list now includes 004 (clinic settings) and
005 (assistant proposals). Without them the assistant would fail on AWS.

## Alternatives considered

- **Long-lived Bedrock API key or access keys in a Secret.** Simple, but a stored
  credential that never expires, readable by anyone who can read Secrets in the
  namespace. Rejected by the project rule.
- **A credentials proxy on the host** (like the worker pattern, but serving pods).
  Any pod that can reach it gets the credentials, so it moves the problem rather than
  solving it.
- **EKS Pod Identity.** Needs EKS. ADR 0009 chose k3s to avoid paying for an idle
  control plane.
- **CloudFront in front of the bucket.** Lets the bucket stay private, but adds a
  distribution to create and destroy every session for two public-key documents.
- **The Amazon EKS pod identity webhook on k3s.** Injects the token and variables
  automatically, but needs cert-manager or its own certificates, and more memory on a
  small node. Writing the four lines by hand in one deployment is simpler.

## Consequences

- The API pod gets short-lived credentials for one model, and pods without the service
  account still get nothing. The same pattern can later give the worker and the
  dispatcher their own roles and take the node role away from them (threat model gap).
- The two public documents hold public keys only. Someone who reads them learns the
  cluster's token verification keys, which are designed to be public.
- If the bucket upload fails, the bootstrap stops before Argo CD, so the failure is loud.
- Changing the issuer on a running cluster breaks every token in it. Here the issuer is
  fixed for the node's lifetime, so this only matters if someone edits it by hand.
- The model name is pinned in Terraform and in the gitops overlay. Moving to another
  model is a change in both, reviewed like any other.

## To verify in the first session

1. `kubectl get --raw /.well-known/openid-configuration` shows the bucket as issuer,
   and `curl https://<bucket>.s3.us-east-1.amazonaws.com/openid/v1/jwks` returns the keys.
2. A pod with the `clinicflow-api` service account runs
   `aws sts get-caller-identity` and gets `clinicflow-dev-api`.
3. A pod with the `default` service account gets no credentials.
4. The API pod can call the model, and cannot call another model
   (expect `AccessDeniedException`).
5. The `ModelId` dimension of the token metrics is the profile id. If Bedrock reports
   the base model id instead, change the alarm's dimension.
6. A real conversation through the Assistant tab, with response times measured.
