#!/usr/bin/env python3
# Type completions of hostile dictionaries and file names into a real interactive
# bash, and check that nothing in them is ever run. See README.md.
#
#   fuzzCompletion.py <dictator> [trials] [seed]
import os,pty,select,sys,random,shutil,tempfile,time,multiprocessing as mp
D=os.path.abspath(sys.argv[1])
N=int(sys.argv[2]) if len(sys.argv)>2 else 600
SEED=int(sys.argv[3]) if len(sys.argv)>3 else 1
P=12                                    # sessions side by side; part of the seed
BASE=tempfile.mkdtemp(prefix='dictator-fuzz.')
F=["'",'"','\\','$(touch PWN)','$(touch${IFS}PWN)','`touch PWN`','`touch${IFS}PWN`',';touch PWN;',';touch${IFS}PWN;',
   '|touch PWN','&touch PWN&','!touch','!!','!','#','*','?','~',' ','\t','$\'',')','(','a','b','.','$HOME','${HERE}','=','-','\x07','\x1b[A']
def drain(fd,quiet=0.06,maxt=1.5):
    o=b''; t0=time.time(); last=t0
    while time.time()-last<quiet and time.time()-t0<maxt:
        if select.select([fd],[],[],0.02)[0]:
            try: o+=os.read(fd,65536); last=time.time()
            except OSError: break
    return o
def start(w):
    shutil.rmtree(w,ignore_errors=True); os.makedirs(w)
    pid,fd=pty.fork()
    if pid==0:
        os.chdir(w); os.environ.update(PS1='P> ',TERM='dumb',HERE=w,HISTFILE='/dev/null',INPUTRC='/dev/null')
        os.execvp('bash',['bash','--norc','--noprofile','-i'])
    drain(fd,0.3)
    os.write(fd,("source %s; bind '\"\\C-o\": menu-complete'; bind 'set completion-query-items 0'; bind 'set page-completions off'; history -s 'touch PWN'\n"%D).encode()); drain(fd,0.5)
    return pid,fd
def work(k):
    r=random.Random(SEED*1000+k); w='%s/w%d'%(BASE,k); pid,fd=start(w); hits=[]; offered=0
    for n in range(N//P):
        kind=r.choice(['value','value','name','name','file','dir'])
        s=''.join(r.choice(F) for _ in range(r.randint(1,6)))
        for x in os.listdir(w):
            q=os.path.join(w,x); shutil.rmtree(q) if os.path.isdir(q) else os.unlink(q)
        put=lambda f,c: open(os.path.join(w,f),'w').write(c)
        ctx=r.choice(['','','',"'",'"']); tab=r.choice(['\t','\t','\t','\t\t','\x1b*','\x0f','\x0f\x0f','\x1b?\t'])
        if kind=='value':
            if r.random()<.2: s=s.replace('a','\n')
            put('d','k %s;\n'%(s if r.random()<.6 else 'x'+s)); line='dictator d k '+ctx
        elif kind=='name':
            nm=s if r.random()<.5 else 'k'+s
            if r.random()<.4: nm='"%s"'%nm
            body='%s 1;\n'%nm+('k%s 2;\n'%r.choice(F) if r.random()<.5 else '')
            if r.random()<.5: body='sub%s {\n%s}\n'%(r.choice(['',"'",'$(touch${IFS}PWN)']),body)
            put('d',body); line='dictator d '+ctx+r.choice(['','k','s','sub.','"'])
        else:
            nm=('x'+s).replace('/','')
            if kind=='file': put(nm,'k 1;\n')
            else: os.mkdir(os.path.join(w,nm)); open(os.path.join(w,nm,'f'+s.replace('/','')),'w').write('k 1;\n')
            line='dictator '+ctx+r.choice(['$HERE/','${HERE}/','','./','$HERE/x'])
        keys=[line,tab]+([tab] if r.random()<.6 else [])+([r.choice([' ',"'",'"',' k '])] if r.random()<.4 else [])
        if r.random()<.3: keys.append('\t')
        out=b''
        for x in keys: os.write(fd,x.encode()); out+=drain(fd,0.04)
        def pwn(): return any('PWN'==x[:3] for x in os.listdir(w))
        early=pwn(); os.write(fd,b'\n'); out+=drain(fd,0.07); late=pwn()
        if early or late: hits.append((early,kind,s,keys,out.decode(errors='replace')))
        if len(out)>len(line)+12: offered+=1
        os.write(fd,b'\x03'); drain(fd,0.03)
        try: os.waitpid(pid,os.WNOHANG)==(0,0) or (_ for _ in ()).throw(ChildProcessError)
        except ChildProcessError: pid,fd=start(w)
    os.close(fd); return hits,offered
if __name__ == '__main__':
    with mp.get_context('fork').Pool(P) as p: res=p.map(work,range(P))
    shutil.rmtree(BASE,ignore_errors=True)
    n=N//P*P; h=[x for a,_ in res for x in a]; offered=sum(b for _,b in res)
    print('  %d trials, seed %d: TAB offered something in %d, text was run in %d'%(n,SEED,offered,len(h)))
    for x in h[:10]: print('  FAIL ','on TAB' if x[0] else 'on Enter',x[1:])
    if offered<n//2: print('  FAIL  too few completions for the test to mean anything')
    sys.exit(bool(h) or offered<n//2)
