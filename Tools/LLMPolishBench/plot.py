from pathlib import Path
import json
import matplotlib
matplotlib.use('Agg')
import matplotlib.pyplot as plt
root=Path(__file__).resolve().parents[2]; data=json.loads((root/'docs/research/artifacts/2026-11-local-llm-polish.json').read_text())
plt.rcParams.update({'font.family':'DejaVu Sans','font.size':11,'axes.spines.top':False,'axes.spines.right':False,'svg.fonttype':'none'})
fig=plt.figure(figsize=(8,7),layout='constrained');gs=fig.add_gridspec(2,2,height_ratios=[1,1.1])
labels=['Apple FM','Qwen3.5\n0.8B','Qwen3\n1.7B','Qwen3.5\n2B'];colors=['#576575','#31729a','#31729a','#31729a']
for col,title,values,limit in [(0,'Corrections resolved, out of 13',[8,0,3,1],13),(1,'Grammar corrected, out of 15',[14,7,10,12],15)]:
 ax=fig.add_subplot(gs[0,col]); bars=ax.bar(labels,values,color=colors,width=.6);ax.set_title(title,loc='left',fontsize=12);ax.set_ylim(0,limit+2);ax.set_yticks([0,5,10,limit]);ax.bar_label(bars,padding=4);ax.grid(axis='y',alpha=.15);ax.set_axisbelow(True);ax.tick_params(axis='x',length=0)
ax=fig.add_subplot(gs[1,:]);candidates=['qwen3508','qwen3','qwen35'];names=['Qwen3.5 0.8B','Qwen3 1.7B','Qwen3.5 2B'];local=[];apple=[]
for candidate in candidates:
 p=next(p for p in data['pairedSeries'] if p['candidate']==candidate and p['scope']['tone']=='keepMyWords' and p['scope']['limit'] is None)
 local.append(next(r['shortSeconds']['median'] for r in p['summary'] if r['backend']==candidate));apple.append(next(r['shortSeconds']['median'] for r in p['summary'] if r['backend']=='apple'))
x=list(range(3));a=ax.bar([i-.17 for i in x],apple,width=.32,color=colors[0],label='Paired Apple control');b=ax.bar([i+.17 for i in x],local,width=.32,color=colors[1],label='Local model');ax.bar_label(a,fmt='%.3f',padding=4);ax.bar_label(b,fmt='%.3f',padding=4);ax.set_xticks(x,names);ax.set_ylim(0,.67);ax.set_ylabel('Seconds');ax.set_title('Short-input median latency, 105 fixtures per backend',loc='left',fontsize=12);ax.legend(frameon=False,loc='upper center',ncol=2);ax.grid(axis='y',alpha=.15);ax.set_axisbelow(True)
fig.suptitle('Keep my words: faster did not mean better cleanup',fontsize=14,x=.02,ha='left')
fig.savefig(root/'docs/research/artifacts/2026-11-local-llm-polish.svg',metadata={'Date':None,'Creator':'EchoNode LLMPolishBench'})
path=root/'docs/research/artifacts/2026-11-local-llm-polish.svg'
path.write_text('\n'.join(line.rstrip() for line in path.read_text().splitlines())+'\n')
