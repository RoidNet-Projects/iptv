package tv.check;
import android.app.Activity;
import android.os.Bundle;
import android.util.Log;
import java.io.*;
import java.net.*;
import java.util.*;
import java.util.concurrent.*;
import javax.net.ssl.*;
import org.json.*;

public class Probe extends Activity {
  static final String TAG="HlsCheck";
  static final Map<String,Semaphore> limits=new HashMap<>();
  static synchronized Semaphore limit(String h){
    if(!limits.containsKey(h)) limits.put(h,new Semaphore(2));
    return limits.get(h);
  }
  public void onCreate(Bundle state){
    super.onCreate(state);
    new Thread(new Runnable(){public void run(){try{check();}catch(Exception e){Log.e(TAG,"FAIL "+e.getClass());}}}).start();
  }
  void check() throws Exception {
    Scanner scanner=new Scanner(getAssets().open("channels.json"),"UTF-8").useDelimiter("\\A");
    JSONArray list=new JSONArray(scanner.next());
    List<Runnable> jobs=new ArrayList<>();
    for(int i=0;i<list.length();i++){
      JSONArray sources=list.getJSONObject(i).getJSONArray("sources");
      for(int k=0;k<sources.length();k++){
        final String id=(i+1)+"."+(k+1);
        final JSONObject src=sources.getJSONObject(k);
        if (i==5 || i==132) jobs.add(new Runnable(){public void run(){new Request().test(id,src);}});
      }
    }
    Collections.shuffle(jobs,new Random(9));
    ExecutorService pool=Executors.newFixedThreadPool(10);
    for(Runnable r:jobs)pool.execute(r);
    pool.shutdown();
    if(pool.awaitTermination(25,TimeUnit.MINUTES))Log.i(TAG,"DONE "+jobs.size());
  }
  static class Request {
    URL url;
    String stage="M", ref;
    boolean trusted=false;
    String fetch(URL target,boolean segment)throws Exception{
      for(int i=0;i<6;i++){
        url=target;
        if(!url.getProtocol().matches("https?"))throw new IOException();
        String host=url.getHost();
        for(InetAddress addr:InetAddress.getAllByName(host))
          if(addr.isAnyLocalAddress()||addr.isLoopbackAddress()||addr.isLinkLocalAddress()||addr.isSiteLocalAddress())throw new IOException();
        Semaphore sem=limit(host);
        sem.acquire();
        HttpURLConnection c=null;
        try {
          c=(HttpURLConnection)url.openConnection();
          c.setInstanceFollowRedirects(false);
          c.setConnectTimeout(7000); c.setReadTimeout(7000);
          c.setRequestProperty("User-Agent","Mozilla/5.0");
          if(!ref.isEmpty())c.setRequestProperty("Referer",ref);
          if(segment)c.setRequestProperty("Range","bytes=0-2047");
          int code=c.getResponseCode(); Log.i(TAG,"R response "+stage+" "+host+" "+code);
          if(c instanceof HttpsURLConnection)trusted=true;
          if(code>=300&&code<400&&c.getHeaderField("Location")!=null){
            target=new URL(url,c.getHeaderField("Location"));continue;
          }
          if(code/100!=2)return "HTTP"+code;
          try(InputStream stream=c.getInputStream()){
            ByteArrayOutputStream out=new ByteArrayOutputStream();
            byte[] b=new byte[4096];
            for(int n;out.size()<262144&&(n=stream.read(b))>0;){
              if(segment){while(stream.read(b)>0){} return "OK";}
              out.write(b,0,n);
            }
            return out.toString("UTF-8").trim();
          }
        } finally{if(c!=null)c.disconnect();sem.release();}
      }
      throw new IOException();
    }
    String probe(JSONObject src)throws Exception{
      ref=src.optString("ref","");
      URL next=new URL(src.getString("url"));
      for(int depth=0;depth<=3;depth++){
        stage=depth==0?"M":"V";
        String m=fetch(next,false);
        if(!m.contains("#EXTM3U"))return m.startsWith("HTTP")&&m.length()==7?m:"FORMAT";
        boolean master=m.contains("#EXT-X-STREAM-INF");
        List<String> links=new ArrayList<>();
        for(String line:m.split("\n")){
          String v=line.trim(); if(!v.isEmpty()&&!v.startsWith("#"))links.add(v);
        }
        if(links.isEmpty())return "EMPTY";
        if(master){
          next=new URL(url,links.get(0));
          java.util.regex.Matcher audio=java.util.regex.Pattern.compile("#EXT-X-MEDIA:[^\\n]*TYPE=AUDIO[^\\n]*URI=\\\"([^\\\"]+)").matcher(m);
          if(audio.find()){
            stage="A";String s=fetch(new URL(url,audio.group(1)),false);
            if(!s.contains("#EXTM3U"))return "AUDIO";
          }
        }else{
          stage="S";
          return fetch(new URL(url,links.get(Math.max(0,links.size()-3))),true);
        }
      }
      return "DEPTH";
    }
    void test(String id,JSONObject src){
      String result;
      try{result=probe(src);}
      catch(Exception e){
        result=e.getClass().getSimpleName();
        for(Throwable t=e;t!=null;t=t.getCause()){
          String msg=String.valueOf(t.getMessage()).toLowerCase(Locale.US);
          if(msg.contains("protocol_version") || msg.contains("protocol version")){result="PROTOCOL";break;}
          if(msg.contains("handshake failure")){result="HANDSHAKE";break;}
          if(msg.contains("trust anchor")){result="ROOT";break;}
          if(msg.contains("expired"))result="EXPIRED";
          else if(msg.contains("hostname")||msg.contains("not verified"))result="HOST";
        }
      }
      Log.i(TAG,"R "+id+" "+stage+" "+result+" "+(url==null?"none":url.getHost())+" "+(trusted?1:0));
    }
  }
}
