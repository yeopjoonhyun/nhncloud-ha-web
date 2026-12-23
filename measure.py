"""장애 실험 1회: 1초마다 사이트에 요청하면서 web-1에 5분 동안 장애를 일으킨다.

웹 서버 멈춤: caffeinate -i python3 measure.py        (약 9분, 결과는 results/에 저장)
무응답:       caffeinate -i python3 measure.py drop   (방화벽이 웹 요청을 말없이 버림)
계산 검사:    python3 measure.py --self-test          (서버에 접속하지 않음)
"""
import csv
import http.client
import json
import subprocess
import sys
import threading
import time
from datetime import datetime
from pathlib import Path
from urllib.parse import urlsplit

ROOT = Path(__file__).resolve().parent
NORMAL, DOWN, AFTER = 60, 300, 180  # 정상, 멈춤, 다시 켠 뒤 기록하는 시간(초)
TIMEOUT = 5  # 이 시간 안에 응답이 없으면 실패
DROP_RULE = "INPUT -p tcp --dport 80 -j DROP"
# 장애 이름: (설명, 일으키는 명령, 되돌리는 명령). 서버를 다시 시작해도 방화벽 규칙은 사라진다.
FAULTS = {
    "stop": ("웹 서버 멈춤", "sudo systemctl stop nginx", "sudo systemctl start nginx"),
    "drop": ("무응답", f"sudo iptables -I {DROP_RULE}", f"sudo iptables -D {DROP_RULE}"),
}
SETTINGS = {(20, 10, 5): "A", (5, 3, 2): "B"}


def request(host, port, sent, rows):
    """요청 1건을 보내고 (보낸 시각, 응답 코드, 응답한 서버, 걸린 시간)을 남긴다."""
    status, server = 0, ""  # 0 = 응답 없음
    began = time.monotonic()
    conn = http.client.HTTPConnection(host, port, timeout=TIMEOUT)
    try:
        conn.request("GET", "/")
        response = conn.getresponse()
        body = response.read(200).decode(errors="replace").strip()
        status = response.status
        server = body.removeprefix("ha-web: ") if body.startswith("ha-web: ") else ""
    except (OSError, http.client.HTTPException) as error:
        server = type(error).__name__
    finally:
        conn.close()
    rows.append((sent, status, server, time.monotonic() - began))


def summarize(rows, stopped, started):
    """멈춘 동안의 실패 수와 복구 시간을 계산한다."""
    rows = sorted(rows)
    failed = [r for r in rows if r[1] != 200]
    down = [r for r in rows if stopped <= r[0] < started]
    last_fail = max((r[0] for r in down if r[1] != 200), default=None)
    if last_fail is None:
        recovery = 0.0
    else:
        # 마지막 실패 뒤의 첫 정상 응답. 없으면 멈춘 동안 복구되지 않은 것이다.
        recovery = next((r[0] - stopped for r in down if r[0] > last_fail), None)
    back = next((r[0] - started for r in rows if r[0] >= started and r[1] == 200 and r[2] == "ha-web-1"), None)
    return {
        "전체 요청": len(rows),
        "실패한 요청": len(failed),
        "멈추기 전 실패": sum(r[0] < stopped for r in failed),
        "멈춘 동안 실패": sum(stopped <= r[0] < started for r in failed),
        "다시 켠 뒤 실패": sum(r[0] >= started for r in failed),
        "복구 시간(초)": None if recovery is None else round(recovery, 1),
        "web-1 복귀 시간(초)": None if back is None else round(back, 1),
    }


def ssh(ip, command):
    subprocess.run(
        ["ssh", "-i", str(Path.home() / ".ssh/nhncloud-ha-web-rsa"),
         "-o", "BatchMode=yes", "-o", "ConnectTimeout=10",
         "-o", "StrictHostKeyChecking=accept-new",
         # 접속을 미리 열어 두고 재사용해, 멈춘 시각의 오차를 줄인다.
         "-o", "ControlMaster=auto", "-o", "ControlPath=~/.ssh/ha-%C", "-o", "ControlPersist=900",
         f"ubuntu@{ip}", command],
        check=True, timeout=30)


def main(fault):
    label, break_it, fix_it = FAULTS[fault]
    out = json.loads(subprocess.run(["terraform", f"-chdir={ROOT / 'terraform'}", "output", "-json"],
                                    check=True, capture_output=True, text=True).stdout)
    if "site_url" not in out:
        sys.exit("서버가 없습니다. 먼저 terraform apply를 실행하세요.")
    url, ip, check = (out[k]["value"] for k in ("site_url", "web_1_public_ip", "health_check"))
    setting = SETTINGS.get((check["delay"], check["timeout"], check["max_retries"]))
    if setting is None:
        sys.exit(f"설정 A도 B도 아닙니다: {check}")
    site = urlsplit(url)
    host, port = site.hostname, site.port or 80

    ssh(ip, "systemctl is-active nginx")
    ready = []
    for _ in range(10):
        request(host, port, time.time(), ready)
    if any(r[1] != 200 for r in ready) or {r[2] for r in ready} != {"ha-web-1", "ha-web-2"}:
        sys.exit("두 서버가 모두 정상 응답할 때 시작하세요. 1~2분 뒤 다시 실행해 보세요.")

    folder = ROOT / "results"
    folder.mkdir(exist_ok=True)
    began = time.time()
    name = f"{setting}-{fault}-{datetime.fromtimestamp(began):%Y%m%d-%H%M%S}"
    print(f"{label}, 설정 {setting}, 약 {(NORMAL + DOWN + AFTER) // 60}분 걸립니다. 끝날 때까지 창을 닫지 마세요.")

    rows, threads, done = [], [], threading.Event()

    def every_second():
        tick = 0
        while not done.wait(max(0, began + tick - time.time())):
            # 요청마다 따로 보내, 응답이 늦어도 다음 요청이 밀리지 않게 한다.
            t = threading.Thread(target=request, args=(host, port, time.time(), rows))
            t.start()
            threads.append(t)
            tick += 1

    sender = threading.Thread(target=every_second)
    sender.start()
    stopped, fixed = None, False
    try:
        time.sleep(NORMAL)
        stopped = time.time()
        ssh(ip, break_it)
        print(f"{datetime.now():%H:%M:%S} web-1에 장애를 일으켰습니다. ({label})")
        time.sleep(max(0, stopped + DOWN - time.time()))
        started = time.time()
        ssh(ip, fix_it)
        fixed = True
        print(f"{datetime.now():%H:%M:%S} web-1을 되돌렸습니다.")
        time.sleep(max(0, started + AFTER - time.time()))
    except BaseException:
        if stopped and not fixed:
            ssh(ip, fix_it)
        print("실험이 중간에 끝나 결과를 저장하지 않았습니다.")
        raise
    finally:
        done.set()
        sender.join()
        for t in threads:
            t.join()

    with open(folder / f"{name}.csv", "w", newline="") as f:
        writer = csv.writer(f)
        writer.writerow(["time", "status", "server", "seconds"])
        for sent, status, server, took in sorted(rows):
            writer.writerow([datetime.fromtimestamp(sent).isoformat(timespec="milliseconds"), status, server, f"{took:.3f}"])
    result = {
        "장애": label,
        "설정": setting,
        "상태 확인": check,
        "멈춘 시각": datetime.fromtimestamp(stopped).isoformat(timespec="milliseconds"),
        "다시 켠 시각": datetime.fromtimestamp(started).isoformat(timespec="milliseconds"),
        **summarize(rows, stopped, started),
    }
    (folder / f"{name}.json").write_text(json.dumps(result, ensure_ascii=False, indent=2) + "\n")
    print(json.dumps(result, ensure_ascii=False, indent=2))


def self_test():
    ok = lambda t, n: (t, 200, f"ha-web-{n}", 0.1)
    bad = lambda t: (t, 503, "", 0.1)
    s = summarize([ok(0, 1), ok(1, 2), bad(2), ok(3, 2), bad(4), ok(5, 2), ok(6, 2), ok(7, 2), ok(8, 1)], 1.5, 6.5)
    assert (s["전체 요청"], s["실패한 요청"], s["복구 시간(초)"], s["web-1 복귀 시간(초)"]) == (9, 2, 3.5, 1.5), s
    assert summarize([ok(0, 1), ok(2, 2), ok(4, 1)], 1, 3)["복구 시간(초)"] == 0
    assert summarize([ok(0, 1), ok(2, 2), bad(2.5), ok(4, 1)], 1, 3)["복구 시간(초)"] is None
    print("계산 검사 통과")


if __name__ == "__main__":
    choice = sys.argv[1] if len(sys.argv) > 1 else "stop"
    if choice == "--self-test":
        self_test()
    elif choice in FAULTS:
        main(choice)
    else:
        sys.exit(f"장애 종류는 {', '.join(FAULTS)} 중 하나입니다.")
