"""Exercise the packaged command against local rsyslog, EasyBuild and Bless."""

import hashlib
import json
import os
from pathlib import Path
import stat
import subprocess
import tempfile
import time

from google.protobuf.json_format import Parse
from opentelemetry.proto.collector.logs.v1.logs_service_pb2 import (
    ExportLogsServiceRequest,
)

KEEP = os.environ.get("KEEP_BIN", "eb-keep-logs")
BLESS = os.environ.get("BLESS_BIN", "bless")
EB = os.environ.get("EB_BIN", "eb")
RSYSLOG = os.environ.get("RSYSLOG_BIN", "rsyslogd")
NAME = "LogProbe-1.0"


def wait_for(receiver, condition):
    deadline = time.monotonic() + 10
    while not condition():
        if receiver.poll() is not None:
            raise RuntimeError("rsyslog exited before the check finished")
        if time.monotonic() >= deadline:
            raise TimeoutError("waiting for the local receiver")
        time.sleep(0.025)


def attempt(folder, env, recipe):
    temp = folder / "eb"
    temp.mkdir(parents=True)
    receipt = folder / "run.bin"
    command = [
        BLESS,
        "--export-run-uuid",
        "--dir",
        folder,
        "--receipt",
        receipt,
        "--",
        KEEP,
        "run",
        "--name",
        NAME,
        "--log-dir",
        folder,
        "--tmp-logdir",
        temp,
        "--",
        EB,
    ]
    if recipe:
        command.extend(["--dry-run", f"--tmp-logdir={temp}", recipe])
    else:
        command.append("--version")
    result = subprocess.run(
        command,
        env=dict(env, EASYBUILD_TMP_LOGDIR=str(temp)),
        capture_output=True,
        timeout=90,
    )
    # This checks the bytes of a private fixture, without establishing issuer trust.
    digest = hashlib.sha256(receipt.read_bytes()).hexdigest()
    verified = subprocess.check_output(
        [
            BLESS,
            "verify",
            receipt,
            "--receipt-sha256",
            digest,
            "--job-id",
            env["SLURM_JOB_ID"],
            "--otlp",
        ],
        timeout=30,
    )
    request = Parse(verified.decode(), ExportLogsServiceRequest())
    (resource,) = request.resource_logs
    (scope,) = resource.scope_logs
    (event,) = scope.log_records
    fields = {field.key: field.value for field in event.attributes}
    assert fields["bless.receipt.sha256"].string_value == digest
    assert fields["process.exit.code"].int_value == result.returncode
    assert event.severity_number == (17 if recipe else 9)
    assert str(folder.parent).encode() not in verified and NAME.encode() not in verified
    if recipe:
        assert 0 < result.returncode < 126
        for suffix in ("stdout.log", "failed.ebout.log"):
            path = folder / f"{NAME}.{suffix}"
            assert path.is_file() and stat.S_IMODE(path.stat().st_mode) == 0o600
    else:
        assert result.returncode == 0
    return fields["bless.run.id"].string_value, result.returncode


def check(root, receiver, sock, events):
    wait_for(receiver, sock.exists)
    env = dict(
        os.environ,
        EB_KEEP_LOGS_SYSLOG=f"unix://{sock}",
        EB_KEEP_LOGS_SYSLOG_PEN="32473",
        EASYBUILD_PREFIX=str(root / "build"),
        EASYBUILD_OUTPUT_STYLE="basic",
    )
    env.pop("BLESS_RUN_UUID", None)
    env.setdefault("SLURM_JOB_ID", "12345")
    # EasyBuild rejects this incomplete recipe in a dry run.
    recipe = root / f"{NAME}.eb"
    recipe.write_text(
        "easyblock = 'Bundle'\nname = 'LogProbe'\nversion = '1.0'\ntoolchain = SYSTEM\n"
    )
    runs = dict(attempt(root / tag, env, recipe) for tag in ("first", "retry"))
    success, _ = attempt(root / "success", env, None)
    assert success and success not in runs
    assert len(runs) == 2 and len(set(runs.values())) == 1
    empty = root / "empty"
    empty.mkdir()
    subprocess.run(
        [KEEP, "failed", "2", "Absent", empty, empty / "missing"],
        env=dict(env, BLESS_RUN_UUID="invalid"),
        check=True,
        timeout=15,
    )
    wait_for(
        receiver, lambda: events.exists() and events.read_bytes().count(b"\n") >= 3
    )
    receiver.terminate()
    receiver.wait(timeout=10)
    missing = 0
    for line in events.read_text().splitlines():
        name, severity, body = line.split("|", 2)
        data = json.loads(body)["rfc5424-sd"]["ebkeeplogs@32473"]
        assert severity == "4" and data["job"] == env["SLURM_JOB_ID"]
        if name == "EB_KEEP_NONE":
            assert data["kept"] == "0" and "runuuid" not in data
            missing += 1
        else:
            assert name == "EB_KEEP_FAILED" and int(data["kept"]) >= 1
            assert int(data["status"]) == runs.pop(data["runuuid"])
    assert missing == 1 and not runs
    print("Verified two failed attempts, a success and a missing log in one job.")


def main(root):
    sock = root / "receiver.sock"
    events = root / "events"
    conf = root / "rsyslog.conf"
    conf.write_text(f'''global(workDirectory="{root}")
module(load="imuxsock" SysSock.Use="off")
module(load="mmpstrucdata")
input(type="imuxsock" Socket="{sock}" UseSpecialParser="off")
template(name="parsed" type="string" string="%msgid%|%syslogseverity%|%$!%\\n")
if $app-name == "eb-keep-logs" then {{
  action(type="mmpstrucdata")
  action(type="omfile" file="{events}" template="parsed")
  stop
}}
''')
    command = [RSYSLOG, "-i", root / "local.pid", "-f", conf, "-n"]
    subprocess.run(command + ["-N1"], check=True, timeout=10)
    with subprocess.Popen(command) as receiver:
        try:
            check(root, receiver, sock, events)
        finally:
            if receiver.poll() is None:
                receiver.kill()


if __name__ == "__main__":
    if not __debug__:
        raise RuntimeError("Enable Python assertions for this check.")
    os.umask(0o077)
    with tempfile.TemporaryDirectory(prefix="run-") as tmp:
        main(Path(tmp).resolve())
