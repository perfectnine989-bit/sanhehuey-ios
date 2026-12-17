package libbox

import (
 "context"
 "strings"
)

func validRouteReply(apple bool,code int,body string)bool{
 if apple{return code==200 && strings.Contains(body,"<TITLE>Success</TITLE>") || code==200 && strings.Contains(body,"<title>Success</title>")}
 return code==204 && body==""
}

// At most four parallel TLS handshakes in the iOS extension.
func firstHealthy(parent context.Context,tags []string,probe func(context.Context,string)bool) string {
 ctx,cancel:=context.WithCancel(parent)
 defer cancel()
 replies:=make(chan string,len(tags))
 queue:=make(chan string,len(tags))
 for _,tag:=range tags{queue<-tag}
 close(queue)
 for i:=0;i<4 && i<len(tags);i++{
  go func(){
   for tag:=range queue {
    if ctx.Err()!=nil{return}
    if probe(ctx,tag){replies<-tag;return}
    replies<-""
   }
  }()
 }
 for range tags {
  select {
  case <-ctx.Done():return ""
  case tag:=<-replies:if tag!="" && ctx.Err()==nil{return tag}
  }
 }
 return ""
}
