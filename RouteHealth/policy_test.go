package libbox
import("testing";"context";"time")
func TestProbePolicy(t *testing.T){
 if !validRouteReply(false,204,"") || validRouteReply(false,200,"login") || validRouteReply(true,403,"<title>Success</title>") || !validRouteReply(true,200,"<TITLE>Success</TITLE>"){t.Fatal("validation")}
 ctx,cancel:=context.WithTimeout(context.Background(),time.Second)
 defer cancel()
 tags:=[]string{"a","b","c","d","e","f","g","h"}
 if firstHealthy(ctx,tags,func(_ context.Context,s string)bool{return s=="h"})!="h"{t.Fatal("last route")}
 if firstHealthy(ctx,tags,func(_ context.Context,s string)bool{return false})!="" || ctx.Err()!=nil{t.Fatal("outage")}
 if firstHealthy(ctx,tags,func(c context.Context,s string)bool{if s=="b"{return true};<-c.Done();return false})!="b"{t.Fatal("slow routes")}
 cancel()
 if firstHealthy(ctx,tags,func(_ context.Context,s string)bool{return true})!=""{t.Fatal("cancel")}
}