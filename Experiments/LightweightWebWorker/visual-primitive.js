// Uses only public Lightweight Charts series primitive APIs. The chart retains
// time/price geometry, all gestures, axis scales and ordinary data rendering.
(()=>{
  const lower=(a,x)=>{let l=0,r=a.length;while(l<r){const m=(l+r)>>>1;if(a[m].time<x)l=m+1;else r=m;}return l;};
  const fontSize=size=>typeof size==='number'&&Number.isFinite(size)?Math.max(7,Math.min(36,size)):({tiny:9,small:11,normal:12,large:15,huge:18,auto:12}[String(size)]||12);
  class Primitive {
    constructor(kind){this.kind=kind;this.models=[];this.painted=0;this.requestUpdate=null;
      const owner=this;
      this.view={zOrder:()=>kind==='fills'?'bottom':'top',renderer:()=>({draw(target){owner.draw(target);}})};
    }
    attached(p){this.chart=p.chart;this.series=p.series;this.requestUpdate=p.requestUpdate;this.requestUpdate();}
    detached(){this.chart=this.series=this.requestUpdate=null;}
    paneViews(){return [this.view];}
    updateAllViews(){}
    setModels(models){this.models=models;this.requestUpdate?.();}
    draw(target){
      if(!this.chart||!this.series)return;
      const scale=this.chart.timeScale(),range=scale.getVisibleRange();
      if(!range||typeof range.from!=='number'||typeof range.to!=='number')return;
      const x=t=>scale.timeToCoordinate(t),y=v=>this.series.priceToCoordinate(v),valid=(...v)=>v.every(q=>typeof q==='number'&&Number.isFinite(q));
      let painted=0;
      target.useMediaCoordinateSpace(({context:c,mediaSize})=>{
        c.save();c.beginPath();c.rect(0,0,mediaSize.width,mediaSize.height);c.clip();
        if(this.kind==='fills'){
          for(const f of this.models){
            const a=f.samples,l=Math.max(1,lower(a,range.from)-1),r=Math.min(a.length,lower(a,range.to)+2);
            for(let i=l;i<r;i++){
              const A=a[i-1],B=a[i];
              if(B.index!==A.index+1)continue;
              const xa=x(A.time),xb=x(B.time),a1=y(A.y1),a2=y(A.y2),b1=y(B.y1),b2=y(B.y2);
              const ta=y(A.top),ba=y(A.bottom),tb=y(B.top),bb=y(B.bottom);
              if(!valid(xa,xb,a1,a2,b1,b2,ta,ba,tb,bb)||xb<=xa)continue;
              // Clip the original fill anchors, then paint endpoint gradients
              // over the two half-strips. Visual approximation only; no signal
              // calculation or change to upstream price/color values.
              c.save();c.beginPath();c.moveTo(xa,a1);c.lineTo(xb,b1);c.lineTo(xb,b2);c.lineTo(xa,a2);c.closePath();c.clip();
              const mid=(xa+xb)/2;
              const gradient=(top,bottom,tc,bc)=>{const g=c.createLinearGradient(0,top,0,bottom===top?top+0.001:bottom);g.addColorStop(0,tc);g.addColorStop(1,bc);return g;};
              c.fillStyle=gradient(ta,ba,A.topColor,A.bottomColor);c.fillRect(xa,Math.min(a1,a2,b1,b2),mid-xa,Math.max(a1,a2,b1,b2)-Math.min(a1,a2,b1,b2));
              c.fillStyle=gradient(tb,bb,B.topColor,B.bottomColor);c.fillRect(mid,Math.min(a1,a2,b1,b2),xb-mid,Math.max(a1,a2,b1,b2)-Math.min(a1,a2,b1,b2));
              c.restore();painted++;
            }
          }
        }else if(this.kind==='brokenLine'){
          // Native Lightweight series owns the axis/autoscale. Vela's pinned
          // contiguous-run helper owns gap geometry; never bridge missing rows.
          for(const line of this.models){
            const a=line.data,l=Math.max(0,lower(a,range.from)-1),r=Math.min(a.length-1,lower(a,range.to)+1);
            const runs=QihuiVelaInteraction.closeRuns(l,r,i=>{
              const p=a[i],px=x(p.time),py=typeof p.value==='number'?y(p.value):null;
              return valid(px,py)?{x:px,y:py,color:p.color||line.color||'#b0b0b0'}:null;
            });
            c.lineWidth=Math.max(1,Math.min(4,Math.round(line.width)));c.lineJoin='round';
            c.setLineDash(line.lineStyle?.includes('dash')?[6,4]:line.lineStyle?.includes('dot')?[2,2]:[]);
            for(const run of runs)for(let i=1;i<run.length;i++){
              const a=run[i-1],b=run[i];
              c.strokeStyle=b.color;c.beginPath();c.moveTo(a.x,a.y);
              if(line.style==='style_steplinebr')c.lineTo(b.x,a.y);
              c.lineTo(b.x,b.y);c.stroke();painted++;
            }
          }
        }else if(this.kind==='tables'){
          // Reuse Vela's actual Canvas table painter, not a visual imitation.
          for(const table of this.models){
            const cells=table.cells.map(row=>row.map(cell=>cell?{
              text:cell.text,textColor:cell.color,bgColor:cell.background,
              hAlign:['left','right','center'].includes(cell.align)?cell.align:'center',
              vAlign:['top','bottom'].includes(cell.valign)?cell.valign:'center',
              textSize:cell.size,fontFamily:cell.fontFamily==='monospace'?'monospace':'default',
              bold:cell.bold,italic:cell.italic,width:cell.width,height:cell.height,
              merged:cell.merged,tooltip:cell.tooltip
            }:null));
            const model={id:'table',paneId:'price',position:table.position,rows:table.rows,columns:table.columns,
              bgColor:table.background,frameColor:table.frameColor,frameWidth:table.frameWidth,
              borderColor:table.borderColor,borderWidth:table.borderWidth,cells,merges:table.merges};
            QihuiVelaInteraction.paintTable(c,model,{paneHeight:mediaSize.height,plotWidth:mediaSize.width,
              theme:{fontFamily:'-apple-system, BlinkMacSystemFont, sans-serif',textColor:'#ffffff'}},[]);
            painted+=cells.flat().filter(cell=>cell&&!cell.merged).length;
          }
        }else{
          const a=this.models,l=Math.max(0,lower(a,range.from)),r=Math.min(a.length,lower(a,range.to)+1);
          for(let i=l;i<r;i++){
            const m=a[i],px=x(m.time);
            if(this.kind==='markers'&&m.shape==='glyph'){
              if(!valid(px)||px<0||px>mediaSize.width)continue;
              const size=fontSize(m.size),pad=4;
              if(mediaSize.height<size+2*pad)continue;
              c.font=size+'px sans-serif';c.textAlign='center';c.textBaseline='middle';c.fillStyle=m.color;
              c.fillText(m.text,px,m.location==='top'?pad+size/2:mediaSize.height-pad-size/2);
              painted++;continue;
            }
            const py=y(m.value);
            if(!valid(px,py)||px<0||px>mediaSize.width||py<0||py>mediaSize.height)continue;
            if(this.kind==='labels'){
              const size=fontSize(m.size);c.font=size+'px sans-serif';c.textAlign='center';c.textBaseline='middle';
              const w=c.measureText(m.text).width+10,h=size+6,up=m.style==='label_up',top=up?py+5:py-h-5;
              c.fillStyle=m.color;c.fillRect(px-w/2,top,w,h);
              c.beginPath();c.moveTo(px,py);c.lineTo(px-4,up?top:top+h);c.lineTo(px+4,up?top:top+h);c.closePath();c.fill();
              c.fillStyle=m.textColor;c.fillText(m.text,px,top+h/2);painted++;continue;
            }
            c.strokeStyle=m.color;c.lineWidth=1.5;c.beginPath();
            if(m.shape.includes('xcross')){c.moveTo(px-3,py-3);c.lineTo(px+3,py+3);c.moveTo(px-3,py+3);c.lineTo(px+3,py-3);}
            else{c.moveTo(px-3,py);c.lineTo(px+3,py);c.moveTo(px,py-3);c.lineTo(px,py+3);}
            c.stroke();painted++;
          }
        }
        c.restore();
      });
      this.painted=painted;
    }
  }
  globalThis.QihuiVisualPrimitive=Primitive;
})();
