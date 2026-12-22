#!/usr/bin/env python3
"""Fake SLURM that imitates TRUBA's rules, for testing autoshotgun's queue escalation locally.

Commands: sbatch, squeue, scancel, sacct (installed as symlinks to this file).

Time is scaled: FAKE_HOUR_SECONDS real seconds = 1 h of cluster time (default 1).
Behaviour is driven by environment variables:
  FAKE_SCRATCH      jobs must be submitted from (or -D) a folder under this path
  FAKE_ESTIMATES    "barbun=84,orfoz=290,hamsi=300": hours until --test-only says a job would start
  FAKE_WAIT         "barbun=3,orfoz=2": hours a real job waits in the queue before it starts
  FAKE_DURATIONS    "METASPADES-B=6": hours the job needs at 56 cores (scaled by 56/cores); default 0.05
  FAKE_MEMNEED      "METASPADES-C=150": GB the job needs; less is an out-of-memory kill
  FAKE_FAIL         "MAXBIN2-A=1": the job fails with this exit status after its duration, with no SLURM message
  FAKE_SPADES       "METASPADES-A=9": a metaSPAdes job that progresses for its first 9 time limits: each one writes
                    one more SPAdes stage file into FAKE_CKPT_DIR/<sample>/pipeline_state/ and the work done counts;
                    after that (and without it) a stopped job starts its stage again: no progress
Keys are matched against the job name (nf-<PROCESS>-<tag>) as substrings.
"""
import json, os, re, signal, subprocess, sys, time, datetime, shlex

STATE = os.environ.get('FAKE_STATE', '/tmp/fakeslurm')
HOUR = float(os.environ.get('FAKE_HOUR_SECONDS', '1'))
SCRATCH = os.environ.get('FAKE_SCRATCH', '/')
os.makedirs(STATE, exist_ok=True)

PARTS = {   # name: (max hours, allowed ntasks-per-node shapes or None for -c style, MaxMemPerCPU MB)
    'debug':  (4,  None,      2170),
    'barbun': (72, [20],      9500),
    'hamsi':  (72, [56],      3400),
    'orfoz':  (72, [56, 112], 2170),
}


def kv(name):
    out = {}
    for item in filter(None, os.environ.get(name, '').split(',')):
        k, v = item.split('=')
        out[k] = float(v)
    return out


def match(table, jobname, default):
    for k, v in table.items():
        if k in jobname:
            return v
    return default


def log(*a):
    with open(os.path.join(STATE, 'calls.log'), 'a') as f:
        f.write(' '.join(a) + '\n')


def parse_time(t):
    # D-HH:MM:SS, HH:MM:SS, MM:SS or minutes
    d = 0
    if '-' in t:
        d, t = t.split('-')
        d = int(d)
    parts = [int(x) for x in t.split(':')]
    if len(parts) == 3:
        h, m, s = parts
    elif len(parts) == 2:
        h, m, s = 0, parts[0], parts[1]
    else:
        h, m, s = 0, parts[0], 0
    return d * 24 + h + m / 60 + s / 3600


def parse_mem(v):
    m = re.match(r'(\d+)([KMGT]?)', v.upper())
    n, u = int(m.group(1)), m.group(2) or 'M'
    return n * {'K': 1 / 1024, 'M': 1, 'G': 1024, 'T': 1024 * 1024}[u]


def parse_opts(tokens):
    """Later options override earlier ones, as in sbatch."""
    o = {'cpus_per_task': 1, 'ntasks_per_node': None, 'nodes': None}
    it = iter(range(len(tokens)))
    i = 0
    while i < len(tokens):
        t = tokens[i]
        def val():
            nonlocal i
            if '=' in t:
                return t.split('=', 1)[1]
            i += 1
            return tokens[i]
        if t in ('-p',) or t.startswith('--partition'):
            o['partition'] = val()
        elif t == '-c' or t.startswith('--cpus-per-task'):
            o['cpus_per_task'] = int(val())
        elif t.startswith('--ntasks-per-node'):
            o['ntasks_per_node'] = int(val())
        elif t == '-N' or t.startswith('--nodes'):
            o['nodes'] = int(val())
        elif t == '-t' or t.startswith('--time'):
            o['time'] = parse_time(val())
        elif t.startswith('--mem-per-cpu'):
            o['mem_per_cpu'] = parse_mem(val())
        elif t == '--mem' or t.startswith('--mem='):
            o['mem'] = parse_mem(val())
        elif t == '-o' or t.startswith('--output'):
            o['output'] = val()
        elif t == '-J' or t.startswith('--job-name'):
            o['name'] = val()
        elif t == '-D' or t.startswith('--chdir'):
            o['chdir'] = val()
        elif t.startswith('--wrap'):
            o['wrap'] = val()
        elif t == '--test-only':
            o['test_only'] = True
        elif t in ('--parsable',):
            o['parsable'] = True
        elif t.startswith('--signal') or t.startswith('--export') or t.startswith('--dependency') or t.startswith('-e'):
            val() if '=' not in t and not t.startswith('--signal') and not t.startswith('--export') and not t.startswith('--dependency') else None
        i += 1
    return o


def check(o, cwd):
    """TRUBA-like checks. Returns an error message or None."""
    where = o.get('chdir') or cwd
    if not os.path.abspath(where).startswith(SCRATCH):
        return ('sbatch: error: Lutfen islerinizi /arf/scratch/ dizini altinda calistiriniz!\n'
                'allocation failure: Job violates accounting/QOS policy (job submit limit, user\'s size and/or time limits)')
    p = o.get('partition', 'orfoz')
    if p not in PARTS:
        return f'sbatch: error: invalid partition specified: {p}'
    maxh, shapes, maxmem = PARTS[p]
    if o.get('time', 1) > maxh + 1e-9:
        return 'sbatch: error: Batch job submission failed: Requested time limit is invalid (missing or exceeds some limit)'
    if shapes:
        if o['cpus_per_task'] != 1 or o['ntasks_per_node'] not in shapes:
            return (f'sbatch: error: {p.capitalize()} kuyruguna gonderilen islerde node basina {shapes[0]} cekirdek talep ediniz.\n'
                    'sbatch: error: Batch job submission failed: Job violates accounting/QOS policy')
        cores = o['ntasks_per_node']
    else:
        cores = o['cpus_per_task'] * (o['ntasks_per_node'] or 1)
        if cores > 56:
            return 'sbatch: error: Batch job submission failed: Job violates accounting/QOS policy'
    if 'mem_per_cpu' in o and o['mem_per_cpu'] > maxmem:
        return 'sbatch: error: Batch job submission failed: Requested node configuration is not available'
    o['cores'] = cores
    o['mem_total_mb'] = o.get('mem') or o.get('mem_per_cpu', 2000) * cores
    return None


def next_id():
    f = os.path.join(STATE, 'next_id')
    n = int(open(f).read()) if os.path.exists(f) else 7300000
    open(f, 'w').write(str(n + 1))
    return n


def save(job):
    json.dump(job, open(os.path.join(STATE, f"job_{job['id']}.json"), 'w'))


def load_all():
    jobs = []
    for f in os.listdir(STATE):
        if f.startswith('job_'):
            try:
                jobs.append(json.load(open(os.path.join(STATE, f))))
            except Exception:
                pass
    return jobs


def sbatch(argv):
    cwd = os.getcwd()
    script = None
    tokens = []
    for a in argv:
        tokens.append(a)
    # the script path is the first non-option argument
    rest = [a for a in argv if not a.startswith('-')]
    o0 = parse_opts(argv)
    if not o0.get('test_only') and not o0.get('wrap'):
        # find script: last arg
        script = argv[-1]
        directives = []
        for line in open(script):
            if line.startswith('#SBATCH'):
                directives += shlex.split(line[len('#SBATCH'):])
        o = parse_opts(directives + argv[:-1])
    else:
        o = o0
    log('sbatch', *argv, '|', json.dumps({k: v for k, v in o.items() if k != 'wrap'}))
    err = check(o, cwd)
    jid = next_id()
    if err:
        print(err, file=sys.stderr)
        return 1
    if o.get('test_only'):
        if os.environ.get('FAKE_TESTONLY') == 'off':
            print('sbatch: error: --test-only is not allowed here', file=sys.stderr)
            return 1
        est = match(kv('FAKE_ESTIMATES'), o['partition'], 0.0)
        start = datetime.datetime.now() + datetime.timedelta(hours=est)
        print(f"sbatch: Job {jid} to start at {start.strftime('%Y-%m-%dT%H:%M:%S')} using {o['cores']} processors "
              f"on nodes {o['partition']}101 in partition {o['partition']}", file=sys.stderr)
        return 0
    name = o.get('name', 'job')
    job = dict(id=jid, name=name, partition=o['partition'], cores=o['cores'], mem_mb=o['mem_total_mb'],
               limit_h=o.get('time', 1), state='PENDING', submit=time.time(), start=None, end=None,
               workdir=cwd, script=os.path.abspath(script), output=os.path.join(cwd, o.get('output', f'slurm-{jid}.out')))
    save(job)
    runner = subprocess.Popen([sys.executable, os.path.abspath(__file__), '_run', str(jid)],
                              start_new_session=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    job['runner'] = runner.pid
    save(job)
    print(f'Submitted batch job {jid}')
    return 0


def run(jid):
    path = os.path.join(STATE, f'job_{jid}.json')
    job = json.load(open(path))
    wait_h = match(kv('FAKE_WAIT'), job['partition'], 0.0)
    time.sleep(wait_h * HOUR)
    job['state'] = 'RUNNING'
    job['start'] = time.time()
    save(job)
    need56 = match(kv('FAKE_DURATIONS'), job['name'], 0.05)          # hours at 56 cores
    need_h = need56 * 56 / max(job['cores'], 1)
    need_mem = match(kv('FAKE_MEMNEED'), job['name'], 0) * 1024
    out = open(job['output'], 'a')
    stamp = datetime.datetime.now().strftime('%Y-%m-%dT%H:%M:%S')
    if need_mem and job['mem_mb'] < need_mem:
        time.sleep(min(need_h, job['limit_h']) * 0.5 * HOUR)
        out.write(f"slurmstepd: error: Detected 1 oom_kill event in StepId={jid}.batch. "
                  f"Some of the step tasks have been OOM Killed.\n")
        out.close()
        open(os.path.join(job['workdir'], '.exitcode'), 'w').write('137')
        job.update(state='OUT_OF_MEMORY', end=time.time(), exit='0:125')
        save(job)
        return
    pfile = os.path.join(STATE, 'progress_' + job['name'] + '.json')
    allowed = match(kv('FAKE_SPADES'), job['name'], 0)
    progress = allowed > (json.load(open(pfile)).get('stops', 0) if os.path.exists(pfile) else 0)
    if os.path.exists(pfile):                                          # work already done (in 56-core hours)
        need56 = max(0.001, need56 - json.load(open(pfile))['done_h'])
    need_h = need56 * 56 / max(job['cores'], 1)
    if need_h > job['limit_h']:
        time.sleep(job['limit_h'] * HOUR)
        prev = json.load(open(pfile)) if os.path.exists(pfile) else {'done_h': 0, 'stops': 0}
        json.dump({'done_h': prev['done_h'] + (job['limit_h'] * job['cores'] / 56 if progress else 0),
                   'stops': prev['stops'] + 1}, open(pfile, 'w'))
        if progress:
            sample = job['name'].split('METASPADES-', 1)[-1]
            d = os.path.join(os.environ.get('FAKE_CKPT_DIR', '/tmp'), sample, 'pipeline_state')
            os.makedirs(d, exist_ok=True)
            n = len(os.listdir(d))
            open(os.path.join(d, f'stage_{n}_k{21 + 12 * n}'), 'w').close()
        stamp = datetime.datetime.now().strftime('%Y-%m-%dT%H:%M:%S')
        out.write(f"slurmstepd: error: *** JOB {jid} ON {job['partition']}101 CANCELLED AT {stamp} DUE TO TIME LIMIT ***\n")
        out.close()
        open(os.path.join(job['workdir'], '.exitcode'), 'w').write('140')
        job.update(state='TIMEOUT', end=time.time(), exit='0:0')
        save(job)
        return
    fail = match(kv('FAKE_FAIL'), job['name'], None)
    if fail is not None:
        time.sleep(need_h * HOUR)
        out.write('tool error: something went wrong\n')
        out.close()
        open(os.path.join(job['workdir'], '.command.err'), 'a').write('tool error: something went wrong\n')
        open(os.path.join(job['workdir'], '.exitcode'), 'w').write(str(int(fail)))
        job.update(state='FAILED', end=time.time(), exit=f'{int(fail)}:0')
        save(job)
        return
    time.sleep(need_h * HOUR)
    out.flush()
    rc = subprocess.call(['bash', job['script']], cwd=job['workdir'], stdout=out, stderr=out)
    job.update(state='COMPLETED' if rc == 0 else 'FAILED', end=time.time(), exit=f'{rc}:0')
    save(job)


def squeue(argv):
    log('squeue', *argv)
    code = {'PENDING': 'PD', 'RUNNING': 'R'}
    for j in load_all():
        if j['state'] in code:
            print(f"{j['id']} {code[j['state']]}")
    return 0


def scancel(argv):
    log('scancel', *argv)
    for a in argv:
        if a.isdigit():
            p = os.path.join(STATE, f'job_{a}.json')
            if os.path.exists(p):
                j = json.load(open(p))
                try:
                    os.killpg(j['runner'], signal.SIGKILL)
                except Exception:
                    pass
                j.update(state='CANCELLED', end=time.time())
                save(j)
    return 0


def hms(sec):
    sec = int(sec)
    return f'{sec // 3600:02d}:{sec % 3600 // 60:02d}:{sec % 60:02d}'


def sacct(argv):
    log('sacct', *argv)
    jid = None
    for i, a in enumerate(argv):
        if a == '-j':
            jid = argv[i + 1]
        elif a.startswith('--jobs='):
            jid = a.split('=')[1]
    if not jid:
        return 0
    p = os.path.join(STATE, f'job_{jid}.json')
    if not os.path.exists(p):
        return 0
    j = json.load(open(p))
    # cluster-time values: real seconds / HOUR = hours
    el = ((j['end'] or time.time()) - (j['start'] or time.time())) / HOUR * 3600
    print('|'.join([str(j['id']), j['state'], hms(el), hms(j['limit_h'] * 3600), f"{int(j['mem_mb'])}M",
                    j.get('exit', '0:0'), j['partition'], str(j['cores'])]) + '|')
    return 0


if __name__ == '__main__':
    cmd = os.path.basename(sys.argv[0])
    if len(sys.argv) > 1 and sys.argv[1] == '_run':
        run(sys.argv[2])
        sys.exit(0)
    sys.exit({'sbatch': sbatch, 'squeue': squeue, 'scancel': scancel, 'sacct': sacct}[cmd](sys.argv[1:]))
