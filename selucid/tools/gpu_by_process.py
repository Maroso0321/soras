import subprocess,re,time,sys
def snap():
    x=subprocess.run(['ioreg','-r','-c','IOGPUDeviceUserClient','-l','-w','0'],capture_output=True,text=True).stdout
    if 'IOUserClientCreator' not in x:
        x=subprocess.run(['ioreg','-l','-w','0'],capture_output=True,text=True).stdout
    out={}
    for blk in re.split(r'\+-o ',x):
        m=re.search(r'"IOUserClientCreator" = "pid (\d+), ([^"]*)"',blk)
        if not m: continue
        t=sum(int(v) for v in re.findall(r'"accumulatedGPUTime"=(\d+)',blk))
        k=(m.group(1),m.group(2))
        out[k]=out.get(k,0)+t
    return out
secs=float(sys.argv[1]) if len(sys.argv)>1 else 5
a=snap(); time.sleep(secs); b=snap()
rows=sorted(((b[k]-a.get(k,0))/1e9/secs*100,k) for k in b if b[k]-a.get(k,0)>0)
for pct,k in rows[::-1][:8]: print('%6.1f%%  %s (pid %s)'%(pct,k[1],k[0]))
if not rows: print('no GPU time recorded; clients:',len(b))
