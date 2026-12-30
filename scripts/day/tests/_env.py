"""Test environment isolation: never read host ~/.config/verticalshell/config.json or push to live services."""
import os

os.environ["VERTICALSHELL_DAY_NO_SYNC"] = "1"
os.environ["VERTICALSHELL_CONFIG"] = "/nonexistent/verticalshell-test-config.json"
os.environ["VERTICALSHELL_TZ"] = "Etc/GMT-4"
os.environ["VERTICALSHELL_LAT"] = "25.2048"
os.environ["VERTICALSHELL_LNG"] = "55.2708"
os.environ.pop("LIFE_HOST", None)
os.environ.pop("VERTICALSHELL_LAB_SSH_HOST", None)
