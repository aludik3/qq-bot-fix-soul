#!/usr/bin/env python3
"""ExecStop helper: write planned-stop marker, SIGTERM the gateway, wait for exit.

This script avoids the circular call problem when using 'hermes gateway stop' as ExecStop.
Instead, it directly:
1. Writes a planned-stop marker file
2. Sends SIGTERM to the gateway process
3. Waits for the process to exit cleanly

Usage in systemd service:
ExecStop=/path/to/gateway-stop-helper.py
"""

import sys
import os
import signal
import time

# Add hermes-agent to path
sys.path.insert(0, '/home/noob-coder/.hermes/hermes-agent')

try:
    from gateway.status import get_running_pid, write_planned_stop_marker, _pid_exists
except ImportError:
    print("Error: Cannot import hermes gateway modules", file=sys.stderr)
    print("Make sure hermes-agent is installed at ~/.hermes/hermes-agent", file=sys.stderr)
    sys.exit(1)


def main():
    """Main function to handle graceful shutdown."""
    # Get the running gateway PID
    pid = get_running_pid(cleanup_stale=False)
    
    if pid is None:
        # No gateway running, exit cleanly
        sys.exit(0)
    
    # Write planned-stop marker before sending SIGTERM
    # This tells the gateway that this is a planned shutdown, not a crash
    try:
        write_planned_stop_marker(pid)
    except Exception as e:
        print(f"Warning: Failed to write planned-stop marker: {e}", file=sys.stderr)
        # Continue anyway - the marker is optional for graceful shutdown
    
    # Send SIGTERM to gateway
    try:
        os.kill(pid, signal.SIGTERM)
    except ProcessLookupError:
        # Process already exited
        sys.exit(0)
    except PermissionError:
        print(f"Error: Permission denied sending SIGTERM to PID {pid}", file=sys.stderr)
        sys.exit(1)
    
    # Wait for gateway to exit (up to 60 seconds)
    # This prevents systemd from sending a second SIGTERM
    for i in range(120):  # 120 * 0.5s = 60s max wait
        if not _pid_exists(pid):
            break
        time.sleep(0.5)
    else:
        # Timeout - gateway didn't exit in time
        print(f"Warning: Gateway (PID {pid}) didn't exit within 60 seconds", file=sys.stderr)
        # Don't force kill - let systemd handle it
    
    sys.exit(0)


if __name__ == '__main__':
    main()
