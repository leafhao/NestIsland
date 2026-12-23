"""Design exercise with synthetic events only. No captured logs, models or telemetry."""
from dataclasses import dataclass


@dataclass(frozen=True)
class Event:
    run: str
    seq: int
    state: str
    user_wait: bool = False
    foreground: bool = False
    hidden: bool = False


def replay(events):
    # Assume the user chose "only notify if intervention is needed".
    latest, alerts = {}, []
    for e in events:
        prev = latest.get(e.run)
        if prev and e.seq <= prev.seq:
            continue
        latest[e.run] = e
        if e.hidden or e.foreground:
            continue
        action = e.state == "failed" or (e.state == "permission" and e.user_wait)
        if action and not (prev and (prev.state, prev.user_wait) == (e.state, e.user_wait)):
            alerts.append(e.run)
    return alerts


A = Event("A", 1, "permission", user_wait=True)
cases = [
    ("后台仍在运行", [Event("A", 1, "idle")], []),
    ("审批由系统处理", [Event("A", 1, "permission")], []),
    ("确实等用户", [A], ["A"]),
    ("重复与心跳", [A, A, Event("A", 2, "permission", True)], ["A"]),
    ("已恢复后旧事件迟到", [Event("A", 2, "running"), A], []),
    ("短暂失败自动重试", [Event("A", 1, "retrying"), Event("A", 2, "done")], []),
    ("最终失败", [Event("A", 2, "failed")], ["A"]),
    ("已在源窗口", [Event("A", 1, "failed", foreground=True)], []),
    ("演示模式", [Event("A", 1, "failed", hidden=True)], []),
    ("不同任务同序号", [A, Event("B", 1, "failed")], ["A", "B"]),
    ("恢复后再次等用户", [A, Event("A", 2, "running"), Event("A", 3, "permission", True)], ["A", "A"]),
    ("完成但没有安装验证", [Event("A", 5, "done")], []),
]
if __name__ == "__main__":
    for title, events, expected in cases:
        actual = replay(events)
        assert actual == expected, (title, actual, expected)
        print(title, "→", ",".join(actual) or "静默")
    print(len(cases), "synthetic checks passed")
