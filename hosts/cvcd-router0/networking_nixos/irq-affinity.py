"""Reconcile IRQ affinities by driver action, never by a boot-specific number."""

import json
import sys
from pathlib import Path

SYS = Path("/sys")
IRQ = Path("/proc/irq")
STATE = Path("/run/router-irq-affinity")


def targets(policy):
    actions = dict(policy["ethernet"])
    usb = policy["usb"]
    device = SYS / "class/net" / usb["device"] / "device"
    # The NIC can be on the USB 3 root hub while the IRQ is named after
    # the USB 2 root hub. Only consider siblings on this particular xHCI.
    for parent in device.resolve().parents:
        if parent.name.startswith("xhci-hcd."):
            for hub in parent.glob("usb[0-9]*"):
                actions[f"xhci-hcd:{hub.name}"] = usb["cpu"]
            break
    return actions


def reconcile(wanted):
    # end0 registers two IRQs with the same action. Match the whole action
    # string so a shared line with an unrelated handler is not reassigned.
    errors = []
    for entry in (SYS / "kernel/irq").glob("[0-9]*/actions"):
        number = entry.parent.name
        saved = STATE / number
        affinity = IRQ / number / "smp_affinity_list"
        try:
            action = entry.read_text().strip()
            if saved.exists():
                owner, previous, pinned = saved.read_text().split()
                if action != owner:
                    saved.unlink()  # IRQ number reused by a different device.
                elif action not in wanted:
                    if affinity.read_text().strip() == pinned:
                        affinity.write_text(previous + "\n")
                    saved.unlink()
            if action not in wanted:
                continue
            cpu = str(wanted[action])
            current = affinity.read_text().strip()
            if current != cpu:
                if not saved.exists():
                    saved.write_text(f"{action} {current} {cpu}\n")
                affinity.write_text(cpu + "\n")
                print(f"IRQ {number} ({action}): {current} -> {cpu}")
        except FileNotFoundError:
            # A device can disappear between sysfs discovery and the write.
            continue
        except OSError as error:
            errors.append(f"IRQ {number}: {error}")
    if errors:
        raise SystemExit("\n".join(errors))


if __name__ == "__main__":
    policy = json.loads(Path(sys.argv[1]).read_text())
    reconcile({} if sys.argv[2:] == ["reset"] else targets(policy))
