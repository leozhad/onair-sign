# IAM Roles Anywhere for On Air

On Air can shorten meeting and page titles with Claude on Amazon Bedrock. It can sign in to
AWS two ways:

| Way | What it uses | Reach |
|---|---|---|
| AWS CLI profile | The profile's own sign-in (SSO, a `credential_process`, keys), through `aws configure export-credentials` | Whatever the profile can do |
| IAM Roles Anywhere | A certificate on this Mac, traded for 1-hour credentials | One role that can only list and call Bedrock models |

Roles Anywhere is the safer choice for a Mac that runs all day. No long-lived keys are stored.

## Set it up from the app

Settings > Calendar > Amazon Bedrock > AWS credentials > IAM Roles Anywhere > **Set Up…**

1. Pick any AWS CLI profile (every profile `aws configure list-profiles` shows, with its
   account number when `~/.aws/config` names one). The role goes in that profile's account,
   so the profile must be able to create IAM roles and CloudFormation stacks. On Air shows
   the account and role it signs in as, so you can check it's the right one. It uses this
   profile only for the setup, for Remove, and for a model's first use (below).
2. Pick the Region. **Names** sets the stack and certificate names (defaults:
   `on-air-bedrock`, `<your user name>-onair`). The model is picked in Settings, not here.
3. Click **Set Up**. On Air then:
   - makes a private CA (ECDSA P-384) and signs a certificate for this Mac with it, then
     throws the CA's key away, so no one can make another certificate;
   - deploys `OnAirApp/Resources/roles-anywhere.yaml` as a CloudFormation stack: a trust
     anchor, a Roles Anywhere profile, and a role that trusts only certificates with this
     CN from this trust anchor. The role may call `bedrock:InvokeModel` on inference
     profiles in that Region and on foundation models, and read the two model lists
     (`ListInferenceProfiles`, `ListFoundationModels`). Nothing else;
   - downloads AWS's `aws_signing_helper` 1.8.6 and checks it against the SHA-256 that AWS
     publishes;
   - saves `cert.pem`, `key.pem` (mode 600) and `aws.json` in
     `~/Library/Application Support/On Air/AWS` (mode 700);
   - tests Bedrock with the model chosen in Settings, then switches titles to the new role.

The certificate lasts two years. To renew it, click **Set Up Again…**; the stack is updated
with a new CA. **Remove…** deletes the stack and the files, and goes back to the CLI profile.

If the Bedrock test fails with a model access message, open Model access in the Amazon
Bedrock console for that Region (Anthropic models ask for a one-time use case form), then
click **Test**.

## Set it up by hand

**Set Up by Hand…** shows the same steps as Terminal commands, each with a Copy button, and
**Save Template…** saves the CloudFormation template. In short:

1. Make a CA and a certificate with OpenSSL (the commands work with the LibreSSL in macOS).
2. `aws cloudformation deploy --template-file roles-anywhere.yaml --stack-name on-air-bedrock --capabilities CAPABILITY_NAMED_IAM ...`
3. Write the stack's outputs, the Region and the model to `aws.json`.
4. Download `aws_signing_helper` and check its SHA-256.
5. In Settings, choose IAM Roles Anywhere and point **Files** at the folder and the helper.

AWS's guide: [IAM Roles Anywhere](https://docs.aws.amazon.com/rolesanywhere/latest/userguide/introduction.html),
and the [credential helper downloads and checksums](https://docs.aws.amazon.com/rolesanywhere/latest/userguide/credential-helper.html).

## What to know

- Set Up runs once with admin-level rights (IAM roles and CloudFormation). The role it leaves
  behind can only list and call Bedrock models. To limit it, deploy the template by hand
  with `ModelIdPattern`, for example `anthropic.claude-*`.
- A model from another company (Meta, Mistral, OpenAI and others) that nobody in the account
  has used yet starts with an AWS Marketplace subscription on its first call, which needs
  Marketplace permissions the role doesn't have. Set Up makes that first call with the admin
  profile for the model it tests. For another model, run it once in the Bedrock console's
  playground, or pick it while Settings uses the CLI profile; then the role can call it too.
- The same setup runs from Terminal:
  `"~/Applications/On Air.app/Contents/MacOS/OnAir" --roles-anywhere-setup --profile NAME --region us-west-2`
- The Mac's private key is a file only your user can read. Anyone who can read your files
  as you could use it to call that one model until the certificate expires or you click
  Remove (or disable the trust anchor in the IAM Roles Anywhere console).
- `busybar-push` uses the same files and role, with the model in `aws.json`.

## Choosing a model

Settings > Calendar > Amazon Bedrock > **Model** lists the text models in the Region by name, read
from Bedrock: Anthropic, then Amazon, then every other provider, each newest first, through
an inference profile (US, EU, Global) or on demand in the Region. A model Bedrock marks as
legacy shows its retirement date. Models that need a video or speech, not text, are left out. **Automatic** is the default: the newest Claude Haiku that
isn't legacy, from the US, EU or Asia Pacific profile that suits the Region, else the
global one. If a model rejects a setting (newer Claude models choose their own temperature),
On Air drops it and asks again. On Air reads the list once a day. If a call fails because the model is gone or
not allowed, it reads the list again and retries once, so a retired model doesn't stop
titles. Nobody has to type a model ID or an ARN.
