"""Resolve cached Flutter dependencies with all networking denied, or fail closed."""
import os
import pathlib
import platform
import pwd
import shutil
import subprocess
import sys

flutter = pathlib.Path(sys.argv[1]).resolve()
command = [str(flutter), '--suppress-analytics', 'pub', 'get', '--offline', '--enforce-lockfile']
safe = {key: os.environ[key] for key in ('PATH', 'HOME', 'LANG', 'TMPDIR', 'PUB_CACHE', 'FLUTTER_ROOT')
        if key in os.environ}
safe.update(CI='true', FLUTTER_SUPPRESS_ANALYTICS='true', DART_SUPPRESS_ANALYTICS='true',
            NO_GCE_CHECK='true', AWS_EC2_METADATA_DISABLED='true', GCE_METADATA_DISABLED='true')
if platform.system() == 'Linux':
    # Create an empty network namespace, then drop back to the original runner UID.
    # No resolver socket, metadata endpoint or proxy is reachable in this process.
    user = pwd.getpwuid(os.getuid())
    required = ('sudo', 'unshare', 'setpriv', 'env')
    if not all(shutil.which(name) for name in required):
        raise SystemExit('Network isolation tools unavailable; no online fallback permitted')
    command = ['sudo', 'unshare', '--net', '--', 'setpriv',
               '--reuid', str(user.pw_uid), '--regid', str(user.pw_gid), '--init-groups',
               'env', '-i', *[f'{key}={value}' for key, value in safe.items()], *command]
elif platform.system() == 'Darwin':
    sandbox = '/usr/bin/sandbox-exec'
    if not pathlib.Path(sandbox).is_file():
        raise SystemExit('Network isolation unavailable; no online fallback permitted')
    command = [sandbox, '-p', '(version 1) (allow default) (deny network*)', *command]
else:
    raise SystemExit('No supported network isolation for this build host')
subprocess.run(command, env=safe, check=True)
