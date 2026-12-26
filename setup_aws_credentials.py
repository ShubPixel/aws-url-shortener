#!/usr/bin/env python3
"""Save AWS credentials without needing PowerShell script execution.

Run:  python setup_aws_credentials.py

Works for normal AWS accounts and for AWS Academy Learner Lab accounts
(which also require a session token).
"""

import getpass
import os
import subprocess
import sys
import warnings


def ask_secret(label: str) -> str:
    # Never fall back to visible input when there is no interactive terminal.
    with warnings.catch_warnings():
        warnings.simplefilter("error", getpass.GetPassWarning)
        return getpass.getpass(label).strip()


def main() -> int:
    print("== AWS credential setup ==")
    print("Paste the values when prompted. Secret input is hidden.")
    print()

    try:
        access_key = ask_secret("Access Key ID (hidden): ")
        secret_key = ask_secret("Secret Access Key (hidden): ")
        token = ask_secret("Session Token (hidden, press Enter if none): ")
    except (getpass.GetPassWarning, EOFError):
        print("Run this helper in an interactive terminal.", file=sys.stderr)
        return 1
    region = input("Region [us-east-1]: ").strip() or "us-east-1"

    if not access_key or not secret_key:
        print("ERROR: access key and secret key are required.", file=sys.stderr)
        return 1

    aws_dir = os.path.join(os.path.expanduser("~"), ".aws")
    os.makedirs(aws_dir, mode=0o700, exist_ok=True)

    cred_path = os.path.join(aws_dir, "credentials")
    config_path = os.path.join(aws_dir, "config")
    if any(os.path.exists(path) for path in (cred_path, config_path)):
        print("This replaces both AWS files, including all saved profiles.")
        if input("Type REPLACE to continue, or press Enter to cancel: ") != "REPLACE":
            return 1
    lines = [
        "[default]",
        f"aws_access_key_id = {access_key}",
        f"aws_secret_access_key = {secret_key}",
    ]
    if token:
        lines.append(f"aws_session_token = {token}")
    with open(cred_path, "w", encoding="ascii",
              opener=lambda path, flags: os.open(path, flags, 0o600)) as fh:
        if os.name != "nt":
            os.chmod(cred_path, 0o600)
        fh.write("\n".join(lines) + "\n")

    with open(config_path, "w", encoding="ascii") as fh:
        fh.write(f"[default]\nregion = {region}\noutput = json\n")

    # Lock the files down to the current user on Windows.
    if os.name == "nt":
        try:
            subprocess.run(
                ["icacls", cred_path, "/inheritance:r", "/grant:r", f"{os.getlogin()}:F"],
                check=True,
                capture_output=True,
            )
        except (OSError, subprocess.CalledProcessError):
            print("Could not restrict access to the AWS credentials file. Check its permissions.", file=sys.stderr)
            return 1

    print()
    print("Saved credentials in the local AWS profile.")
    print("Verifying identity...")
    print()

    result = subprocess.run(
        [sys.executable, "-m", "awscli", "sts", "get-caller-identity"],
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
    )
    print("Identity verified." if result.returncode == 0 else "AWS verification failed. Check your CLI and credentials.")
    return result.returncode


if __name__ == "__main__":
    raise SystemExit(main())
