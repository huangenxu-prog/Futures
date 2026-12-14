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
        }else if(this.kind==='tables'){
          for(const table of this.models){
            const rows=table.cells,cols=Math.max(0,...rows.map(r=>r.length));
            if(!cols||!rows.length)continue;
            const widths=Array(cols).fill(8),heights=Array(rows.length).fill(8);
            for(let j=0;j<rows.length;j++)for(let k=0;k<rows[j].length;k++){
              const cell=rows[j][k];if(!cell)continue;
              const size=fontSize(cell.size);c.font=size+'px sans-serif';
              widths[k]=Math.max(widths[k],c.measureText(cell.text).width+10);heights[j]=Math.max(heights[j],size+6);
            }
            const w=widths.reduce((a,b)=>a+b,0),h=heights.reduce((a,b)=>a+b,0);
            const [vertical,horizontal]=table.position.split('_');
            const left=horizontal==='left'?4:horizontal==='center'?(mediaSize.width-w)/2:mediaSize.width-w-4;
            const top=vertical==='top'?4:vertical==='middle'?(mediaSize.height-h)/2:mediaSize.height-h-4;
            c.fillStyle=table.background;c.fillRect(left,top,w,h);
            let py=top;
            for(let j=0;j<rows.length;j++){
              let px=left;
              for(let k=0;k<cols;k++){
                const cell=rows[j][k];
                if(cell){
                  c.fillStyle=cell.background;c.fillRect(px,py,widths[k],heights[j]);
                  if(table.borderWidth>0){c.strokeStyle=table.borderColor;c.lineWidth=table.borderWidth;c.strokeRect(px,py,widths[k],heights[j]);}
                  c.font=fontSize(cell.size)+'px sans-serif';c.fillStyle=cell.color;c.textBaseline='middle';
                  c.textAlign=['left','right','center'].includes(cell.align)?cell.align:'center';
                  const tx=c.textAlign==='left'?px+5:c.textAlign==='right'?px+widths[k]-5:px+widths[k]/2;
                  c.fillText(cell.text,tx,py+heights[j]/2);painted++;
                }
                px+=widths[k];
              }
              py+=heights[j];
            }
            if(table.frameWidth>0){c.strokeStyle=table.frameColor;c.lineWidth=table.frameWidth;c.strokeRect(left,top,w,h);}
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
