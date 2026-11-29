import {createClient} from 'https://esm.sh/@supabase/supabase-js@2.118.0';
import {readBoundedText} from '../_shared/bounded_body.mjs';
const cors={"Access-Control-Allow-Origin":"*","Access-Control-Allow-Headers":"authorization, x-client-info, apikey, content-type, x-jarvis-key","Access-Control-Allow-Methods":"POST, OPTIONS"};

Deno.serve(async(req:Request)=>{
  if(req.method==="OPTIONS")return new Response("ok",{headers:cors});
  try{
    const serverKey=Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')??'';
    if(!serverKey||req.headers.get('authorization')!=='Bearer '+serverKey)return new Response(JSON.stringify({error:'SERVER_CREDENTIAL_REQUIRED'}),{status:401,headers:{...cors,'Content-Type':'application/json'}});
    if(req.method!=='POST')return new Response(JSON.stringify({error:'METHOD_NOT_ALLOWED'}),{status:405,headers:cors});
    let input;try{input=JSON.parse(await readBoundedText(req,4096));}catch{return new Response(JSON.stringify({error:'INVALID_REQUEST'}),{status:400,headers:cors});}
    const validDate=(s:any)=>typeof s==='string'&&/^\d{4}-\d{2}-\d{2}$/.test(s)&&Number.isFinite(Date.parse(s+'T00:00:00Z'))&&new Date(s+'T00:00:00Z').toISOString().slice(0,10)===s;
    if(!input||!['today_summary','date_range','branch_detail','branches','top_products'].includes(input.action)||
      (input.date_from!==undefined&&!validDate(input.date_from))||(input.date_to!==undefined&&!validDate(input.date_to))||
      (input.date_from&&input.date_to&&input.date_from>input.date_to)||
      (input.action==='branch_detail'&&!/^[a-f0-9]{8}(-[a-f0-9]{4}){3}-[a-f0-9]{12}$/i.test(input.branch_id??'')))return new Response(JSON.stringify({error:'INVALID_REQUEST'}),{status:400,headers:cors});
    const{action,branch_id,date_from,date_to}=input;

    const db=createClient(Deno.env.get('SUPABASE_URL')??'',Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')??'');
    const today=new Date().toISOString().split('T')[0];

    if(action==='today_summary'){
      // Today's sales summary per branch
      const{data,error}=await db.from('orders').select('branch_id,total,status,payment_method,created_at,branches(name)').gte('created_at',today+'T00:00:00+07:00').lt('created_at',today+'T23:59:59+07:00').eq('status','completed');
      if(error)throw new Error('REPORT_UNAVAILABLE');
      // Aggregate manually
      const branches:any=Object.create(null);
      let grandTotal=0,grandCount=0;
      (data||[]).forEach((o:any)=>{
        const bn=(o.branches as any)?.name||'Unknown';
        if(!branches[bn])branches[bn]={name:bn,count:0,total:0,cash:0,qris:0};
        branches[bn].count++;
        branches[bn].total+=Number(o.total)||0;
        if(o.payment_method==='cash')branches[bn].cash+=Number(o.total)||0;
        else branches[bn].qris+=Number(o.total)||0;
        grandTotal+=Number(o.total)||0;
        grandCount++;
      });
      return new Response(JSON.stringify({branches:Object.values(branches),grand_total:grandTotal,grand_count:grandCount,date:today}),{headers:{...cors,'Content-Type':'application/json'}});

    }else if(action==='date_range'){
      const from=date_from||today;
      const to=date_to||today;
      const{data,error}=await db.from('orders').select('branch_id,total,created_at,branches(name)').gte('created_at',from+'T00:00:00+07:00').lte('created_at',to+'T23:59:59+07:00').eq('status','completed');if(error)throw new Error('REPORT_UNAVAILABLE');
      const branches:any=Object.create(null);
      let grandTotal=0,grandCount=0;
      (data||[]).forEach((o:any)=>{
        const bn=(o.branches as any)?.name||'Unknown';
        if(!branches[bn])branches[bn]={name:bn,count:0,total:0};
        branches[bn].count++;
        branches[bn].total+=Number(o.total)||0;
        grandTotal+=Number(o.total)||0;
        grandCount++;
      });
      return new Response(JSON.stringify({branches:Object.values(branches),grand_total:grandTotal,grand_count:grandCount,from,to}),{headers:{...cors,'Content-Type':'application/json'}});

    }else if(action==='branch_detail'){
      if(!branch_id)return new Response(JSON.stringify({error:'branch_id required'}),{headers:{...cors,'Content-Type':'application/json'}});
      const d=date_from||today;
      const{data,error}=await db.from('orders').select('*,order_items(product_name,qty,price,subtotal)').eq('branch_id',branch_id).gte('created_at',d+'T00:00:00+07:00').lte('created_at',d+'T23:59:59+07:00').eq('status','completed').order('created_at',{ascending:false}).limit(50);if(error)throw new Error('REPORT_UNAVAILABLE');
      return new Response(JSON.stringify({orders:data||[],date:d}),{headers:{...cors,'Content-Type':'application/json'}});

    }else if(action==='branches'){
      const{data,error}=await db.from('branches').select('id,name,is_active').order('name');if(error)throw new Error('REPORT_UNAVAILABLE');
      return new Response(JSON.stringify({branches:data||[]}),{headers:{...cors,'Content-Type':'application/json'}});

    }else if(action==='top_products'){
      const d=date_from||today;
      const{data,error}=await db.from('order_items').select('product_name,qty,subtotal,orders!inner(status,created_at)').gte('orders.created_at',d+'T00:00:00+07:00').lte('orders.created_at',(date_to||d)+'T23:59:59+07:00').eq('orders.status','completed');if(error)throw new Error('REPORT_UNAVAILABLE');
      const products:any=Object.create(null);
      (data||[]).forEach((i:any)=>{
        if(!products[i.product_name])products[i.product_name]={name:i.product_name,qty:0,total:0};
        products[i.product_name].qty+=Number(i.qty)||0;
        products[i.product_name].total+=Number(i.subtotal)||0;
      });
      const sorted=Object.values(products).sort((a:any,b:any)=>b.qty-a.qty).slice(0,10);
      return new Response(JSON.stringify({products:sorted,date:d}),{headers:{...cors,'Content-Type':'application/json'}});
    }

    return new Response(JSON.stringify({error:'Unknown action'}),{headers:{...cors,'Content-Type':'application/json'}});
  }catch(e){return new Response(JSON.stringify({error:'REPORT_UNAVAILABLE'}),{status:503,headers:{...cors,'Content-Type':'application/json'}})}
});