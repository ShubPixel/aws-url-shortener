#!/usr/bin/env python3
"""Save AWS credentials without needing PowerShell script execution.

Run:  python setup_aws_credentials.py

Works for normal AWS accounts and for AWS Academy Learner Lab accounts
(which also require a session token).
"""

import getpass
import os
import sys


def ask(label: str, secret: bool = False) -> str:
    if secret:
        return getpass.getpass(label).strip()
    return input(label).strip()


def main() -> int:
    print("== AWS credential setup ==")
    print("Paste the values when prompted. Secret input is hidden.")
    print()

    access_key = ask("Access Key ID: ")
    secret_key = ask("Secret Access Key (hidden): ", secret=True)
    token = ask("Session Token (hidden, press Enter if none): ", secret=True)
    region = ask("Region [us-east-1]: ") or "us-east-1"

    if not access_key or not secret_key:
        print("ERROR: access key and secret key are required.", file=sys.stderr)
        return 1

    aws_dir = os.path.join(os.path.expanduser("~"), ".aws")
    os.makedirs(aws_dir, exist_ok=True)

    cred_path = os.path.join(aws_dir, "credentials")
    lines = [
        "[default]",
        f"aws_access_key_id = {access_key}",
        f"aws_secret_access_key = {secret_key}",
    ]
    if token:
        lines.append(f"aws_session_token = {token}")
    with open(cred_path, "w", encoding="ascii") as fh:
        fh.write("\n".join(lines) + "\n")

    config_path = os.path.join(aws_dir, "config")
    with open(config_path, "w", encoding="ascii") as fh:
        fh.write(f"[default]\nregion = {region}\noutput = json\n")

    # Lock the files down to the current user on Windows.
    if os.name == "nt":
        try:
            import subprocess

            subprocess.run(
                ["icacls", cred_path, "/inheritance:r", "/grant:r", f"{os.getlogin()}:F"],
                check=False,
                capture_output=True,
            )
        except Exception:
            pass

    print()
    print(f"Saved credentials to {aws_dir}")
    print("Verifying identity...")
    print()

    import subprocess

    result = subprocess.run(
        [sys.executable, "-m", "awscli", "sts", "get-caller-identity"],
        text=True,
    )
    return result.returncode


if __name__ == "__main__":
    raise SystemExit(main())
