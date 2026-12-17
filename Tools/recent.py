"""Show a LightCue task across process restarts and rotated local logs."""
import argparse
import datetime as dt
import json
from pathlib import Path

def records(folder):
    for name in ("operations.1.jsonl", "operations.jsonl"):
        path = folder / name
        if path.is_file():
            with path.open("rb") as stream:
                for line in stream:
                    try:
                        item = json.loads(line)
                        item["at"] = dt.datetime.fromisoformat(item["time"].replace("Z", "+00:00")).astimezone()
                        if isinstance(item.get("fields"), dict) and item.get("event") and item.get("task"):
                            yield item
                    except (UnicodeError, ValueError, KeyError, TypeError, AttributeError):
                        continue

def main():
    parser = argparse.ArgumentParser(description="显示轻指本机操作日志，默认显示最近一次失败和最新任务")
    parser.add_argument("--directory",type=Path,default=Path.home()/"Library/Logs/LightCue")
    parser.add_argument("--task",help="指定任务编号前缀")
    parser.add_argument("--last",type=int,help="显示最近 N 个任务")
    args=parser.parse_args()
    events=list(records(args.directory))
    if not events:
        print("没有可读的轻指日志",args.directory)
        return
    ids=list(dict.fromkeys(e["task"] for e in events if e["event"] not in ("launch","permissions","voiceIssue")))
    if args.task:
        tasks={i for i in ids if i.startswith(args.task.upper())}
    elif args.last:
        tasks=set(ids[-max(1,args.last):])
    else:
        tasks=set(ids[-1:])
        last=next((e for e in reversed(events) if e["event"]=="failed"),None)
        if last:
            tasks.add(last["task"])
    for e in reversed(events):
        if e["task"] in tasks and e["fields"].get("parent"):
            tasks.add(e["fields"]["parent"])
    last_status={}
    for e in events:
        if e["event"] in ("launch","voiceIssue","permissions"):
            last_status[e["event"]]=e
    for e in events:
        if e["task"] not in tasks and last_status.get(e["event"])!=e:
            continue
        details=" ".join(f"{k}={v}" for k,v in e["fields"].items() if v!="")
        print(e["at"].strftime("%Y-%m-%d %H:%M:%S"),e["version"],e["task"][:8],e["event"],details)

if __name__ == "__main__":
    main()
