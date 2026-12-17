package libbox

import (
 "context"
 "io"
 "net"
 "net/http"
 "sync"
 "time"

 "github.com/sagernet/sing-box/protocol/group"
 M "github.com/sagernet/sing/common/metadata"
)

type routeHealth struct {
 mu sync.Mutex
 state string
 wake chan struct{}
}

var routeChecks sync.Map

func (s *BoxService) RouteStatus() string {
 if value, ok := routeChecks.Load(s); ok {
  r := value.(*routeHealth)
  r.mu.Lock()
  defer r.mu.Unlock()
  return r.state
 }
 return ""
}

func (s *BoxService) CheckRouteNow() {
 if value,ok:=routeChecks.Load(s); ok {
  select { case value.(*routeHealth).wake <- struct{}{}: default: }
 }
}

// All probes use the exact encrypted outbound under test, never a system dialer.
func (s *BoxService) testRoute(ctx context.Context, tag string, alternate bool) bool {
 out,ok:=s.instance.Outbound().Outbound(tag)
 if !ok {return false}
 target:="https://www.gstatic.com/generate_204"
 if alternate {target="https://www.apple.com/library/test/success.html"}
 tr:=&http.Transport{DisableKeepAlives:true,DisableCompression:true,
  DialContext:func(c context.Context,network,address string)(net.Conn,error){
   return out.DialContext(c,"tcp",M.ParseSocksaddr(address))
  }}
 defer tr.CloseIdleConnections()
 client:=&http.Client{Transport:tr,Timeout:5*time.Second,CheckRedirect:func(*http.Request,[]*http.Request)error{return http.ErrUseLastResponse}}
 req,err:=http.NewRequestWithContext(ctx,"GET",target,nil)
 if err!=nil{return false}
 res,err:=client.Do(req)
 if err!=nil{return false}
 defer res.Body.Close()
 data,err:=io.ReadAll(io.LimitReader(res.Body,4096))
 if err!=nil{return false}
 return validRouteReply(alternate,res.StatusCode,string(data))
}

func (s *BoxService) StartRouteChecks() {
 out,ok:=s.instance.Outbound().Outbound("proxy")
 if !ok{return}
 selector,ok:=out.(*group.Selector)
 if !ok{return}
 health:=&routeHealth{state:"checking",wake:make(chan struct{},1)}
 if _,loaded:=routeChecks.LoadOrStore(s,health);loaded{return}
 go func(){
  defer routeChecks.Delete(s)
  ctx:=s.ctx
  failures:=0
  active:=""
  alternate:=false
  for ctx.Err()==nil {
   var next string
   if active!="" && s.testRoute(ctx,active,alternate){next=active}
   if next=="" {
    candidates:=selector.All()
    haveBackup:=false
    if len(candidates)>0 && candidates[len(candidates)-1]=="backup"{
     candidates=candidates[:len(candidates)-1]
     haveBackup=true
    }
    currentTest:=alternate
    probe:=func(c context.Context,tag string)bool{
     return s.testRoute(c,tag,currentTest) || (c.Err()==nil && s.testRoute(c,tag,!currentTest))
    }
    round,stop:=context.WithCancel(ctx)
    backup:=make(chan bool,1)
    if haveBackup {
     go func(){select{case <-round.Done():return;case <-time.After(4*time.Second):backup<-probe(round,"backup")}}()
    }
    primary:=make(chan string,1)
    go func(){primary<-firstHealthy(round,candidates,probe)}()
    select {
    case next=<-primary:
     if next=="" && haveBackup {select{case ok:=<-backup:if ok{next="backup"};case <-ctx.Done():}}
    case ok:=<-backup:
     if ok{next="backup"}else{next=<-primary}
    case <-ctx.Done():
    }
    stop()
   }
   if ctx.Err()!=nil{return}
   wait:=45*time.Second
   if next!="" && selector.SelectOutbound(next){
    active=next
    failures=0
   }else{
    active=""
    failures++
    wait=time.Duration(5<<min(failures-1,4))*time.Second
   }
   health.mu.Lock()
   health.state=active
   if active==""{health.state="unavailable"}
   health.mu.Unlock()
   alternate=!alternate
   timer:=time.NewTimer(wait)
   select{
   case <-ctx.Done():timer.Stop();return
   case <-health.wake:timer.Stop()
   case <-timer.C:
   }
  }
 }()
}
