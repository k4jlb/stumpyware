#!/usr/bin/env python3 -I
# Reads strace -f output of an installer run and lists every file the installer touched AS ROOT inside a folder the web server or asterisk can write.
# usage: root-touch-parse.py STRACE.LOG DIR [DIR...]   (prints one line per offence, exit 1 if any)
import re, sys
log, dirs = sys.argv[1], [d.rstrip('/') for d in sys.argv[2:]]
uid = {}; comm = {}; out = []
FILE_CALLS = {'openat','open','creat','chown','fchownat','lchown','chmod','fchmodat','fchmodat2','truncate','utimensat','utime','utimes','futimesat','link','linkat','symlink','symlinkat','mknod','mknodat','setxattr','lsetxattr','readlink','readlinkat','statx','newfstatat','stat','lstat','access','faccessat','faccessat2','getxattr','lgetxattr'}
CONTENT = {'openat','open','creat','chown','fchownat','lchown','chmod','fchmodat','fchmodat2','truncate','utimensat','utime','utimes','futimesat','link','linkat','symlink','symlinkat','mknod','mknodat','setxattr','lsetxattr'}
line_re = re.compile(r'^(\d+)\s+(?:\d+\.\d+\s+)?(\w+)\((.*)\)\s+=\s+(-?\d+|\?)')
pending = {}
unf_re = re.compile(r'^(\d+)\s+(?:\d+\.\d+\s+)?(\w+)\((.*?)\s*<unfinished \.\.\.>$')
res_re = re.compile(r'^(\d+)\s+(?:\d+\.\d+\s+)?<\.\.\. (\w+) resumed>(.*)\)\s+=\s+(-?\d+|\?)')
for ln in open(log, errors='replace'):
    mu = unf_re.match(ln)
    if mu: pending[mu.group(1)] = (mu.group(2), mu.group(3)); continue
    mr = res_re.match(ln)
    if mr and mr.group(1) in pending:
        sc0, a0 = pending.pop(mr.group(1))
        ln = '%s %s(%s%s) = %s\n' % (mr.group(1), sc0, a0, mr.group(3), mr.group(4))
    m = line_re.match(ln)
    if not m: 
        m2 = re.match(r'^(\d+)\s+\+\+\+ exited', ln); continue
    pid, sc, args, ret = m.group(1), m.group(2), m.group(3), m.group(4)
    cur = uid.get(pid, 0)
    if sc in ('clone','clone3','fork','vfork') and ret.lstrip('-').isdigit() and int(ret) > 0:
        uid[str(int(ret))] = cur; continue
    if sc in ('setuid','setreuid','setresuid','setfsuid') and ret == '0':
        nums = re.findall(r'\d+', args)
        if nums: uid[pid] = int(nums[0]) if sc != 'setresuid' else int(nums[0]) if nums[0] != '-1' else cur
        continue
    if sc == 'execve' and ret == '0':
        mm = re.match(r'"([^"]+)"', args); comm[pid] = mm.group(1) if mm else ''
        continue
    if cur != 0 or sc not in CONTENT: continue
    if 'systemd-tmpfiles' in comm.get(pid, ''): continue
    paths = re.findall(r'"((?:[^"\\]|\\.)*)"', args)
    for p in paths:
        p = p.replace('\\"','"')
        for d in dirs:
            if p.startswith(d + '/'):
                if sc in ('openat','open') and 'O_DIRECTORY' in args: continue
                out.append(f'{sc} {p}  ({comm.get(pid,"?").split("/")[-1]})')
seen = set()
for o in out:
    if o not in seen: seen.add(o); print(o)
sys.exit(1 if out else 0)
