import boto3
from botocore.config import Config
import subprocess

config = Config(
    use_dualstack_endpoint=True
)

client = boto3.client('ssm', region_name='us-east-2', config=config)
secret = client.get_parameter(Name='/actual-budget/openid-client-secret',
                              WithDecryption=True)

secret_name = "google-oidc-secret"

subprocess.run(
    ["podman", "secret", "create", "--replace", secret_name, "-"],
    input=secret["Parameter"]["Value"],
    text=True,
    check=True,
)