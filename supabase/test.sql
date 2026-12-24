-- Rules test. Runs in one transaction with made-up people and undoes everything.
\set ON_ERROR_STOP on
begin;
insert into auth.users(id,email) values ('00000000-0000-4000-8000-00000000000a','a@example.com'),('00000000-0000-4000-8000-00000000000b','b@example.com'),('00000000-0000-4000-8000-00000000000c','c@example.com');
insert into cliphub.invites(code,admin) values ('owner-code-owner-code-1',true);
create function pg_temp.be(u text) returns void language plpgsql as $$ begin
  perform set_config('request.jwt.claims', case when u is null then '' else json_build_object('sub','00000000-0000-4000-8000-00000000000'||u,'role','authenticated')::text end, true);
  perform set_config('role', case when u is null then 'anon' else 'authenticated' end, true); end $$;
create function pg_temp.no(q text, want text) returns void language plpgsql as $$ begin
  begin execute q; exception when others then if sqlerrm not like '%'||want||'%' then raise exception 'WRONG ERROR % for %', sqlerrm, q; end if; return; end;
  raise exception 'SHOULD HAVE BEEN REFUSED: %', q; end $$;
create function pg_temp.ok(b boolean, what text) returns void language plpgsql as $$ begin if b is not true then raise exception 'FAILED: %', what; end if; end $$;
grant execute on all functions in schema pg_temp to anon, authenticated;
do $$ declare inv text; r jsonb; sid uuid; begin
  perform pg_temp.be(null);
  perform pg_temp.no('select * from cliphub.docs','permission denied');
  perform pg_temp.no('select public.hub_load()','permission denied');
  perform pg_temp.no('select public.hub_shelf()','permission denied');
  perform pg_temp.ok(public.hub_invite_ok('owner-code-owner-code-1') and not public.hub_invite_ok('nope'),'invite check');
  perform pg_temp.be('a');
  perform pg_temp.no('select * from cliphub.docs','permission denied');
  perform pg_temp.no('select public.hub_load()','not_a_member');
  perform pg_temp.no('select public.hub_join(''wrong'',''A'',true)','bad_invite');
  perform pg_temp.no('select public.hub_join(''owner-code-owner-code-1'',''A'',false)','adults_only');
  perform pg_temp.ok((public.hub_join('owner-code-owner-code-1','Owner',true)->>'admin')::boolean,'owner joins');
  inv := public.hub_invite();
  perform public.hub_save('concepts','train','{"name":"Train"}',0);
  perform public.hub_save('concepts','me','{"name":"Just for me","personal":true}',0);
  perform public.hub_save('concepts','sub','{"name":"Sub","parent":"me"}',0);
  perform public.hub_save('creators','c-x','{"name":"Coach X","link":"https://x.example"}',0);
  perform public.hub_save('clips','1','{"url":"u1","app":"YouTube","concepts":["train"],"creator":"c-x","take":"line","notes":"SECRET","use":"SECRET"}',0);
  perform public.hub_save('clips','2','{"url":"u2","concepts":["train"]}',0);
  perform public.hub_save('clips','3','{"url":"u3","concepts":["train","me"],"creator":"c-x"}',0);
  perform public.hub_save('clips','4','{"url":"u4","concepts":["sub"],"creator":"c-x"}',0);
  perform pg_temp.no('select public.hub_share(''2'',true)','cannot_share');
  perform pg_temp.no('select public.hub_share(''3'',true)','cannot_share');
  perform pg_temp.no('select public.hub_share(''4'',true)','cannot_share');
  perform pg_temp.ok(public.hub_share('1',true),'share');
  r := public.hub_save('clips','1','{"x":1}',7); perform pg_temp.ok(r->>'ok'='false' and r->'d'->>'url'='u1','conflict hands back newer copy');
  perform pg_temp.ok(jsonb_array_length(public.hub_load()->'docs')=8,'load');
  perform pg_temp.be('b');
  perform pg_temp.no('select public.hub_shelf()','not_a_member');
  perform public.hub_join(inv,'Bea',true);
  perform pg_temp.be('c'); perform pg_temp.no(format('select public.hub_join(%L,''C'',true)',inv),'bad_invite');
  perform pg_temp.be('b');
  perform pg_temp.ok(jsonb_array_length(public.hub_load()->'docs')=0,'member sees none of owner docs');
  r := public.hub_shelf();
  perform pg_temp.ok(jsonb_array_length(r)=1 and r->0->>'creator'='Coach X' and r->0->>'take'='line' and r::text not like '%SECRET%','shelf shows card, no notes');
  sid := (r->0->>'id')::uuid;
  perform pg_temp.no('select public.hub_invite()','not_allowed');
  perform pg_temp.no('select public.hub_people()','not_allowed');
  perform pg_temp.no(format('select public.hub_take_down(%L)',sid),'not_allowed');
  perform pg_temp.no('select public.hub_remove(''00000000-0000-4000-8000-00000000000a'',true)','not_allowed');
  perform public.hub_report(sid,'why');
  perform public.hub_save('clips','1','{"url":"mine"}',0);
  perform pg_temp.be('a');
  perform pg_temp.ok(public.hub_people()->'reports'->0->>'from'='Bea','owner sees report');
  perform pg_temp.ok((select count(*)=1 from jsonb_array_elements(public.hub_load()->'docs') x where x->>'id'='1' and x->'d'->>'url'='u1'),'same id in two hubs stays separate');
  perform public.hub_take_down(sid);
  perform pg_temp.ok(jsonb_array_length(public.hub_shelf())=0,'taken down');
  perform pg_temp.no('select public.hub_share(''1'',true)','taken_down');
  perform public.hub_save('clips','2',null,1);
  perform pg_temp.ok(jsonb_array_length(public.hub_load()->'docs')=7,'delete');
  perform pg_temp.ok((public.hub_save('clips','2','{"url":"u2"}',0)->>'ok')::boolean,'undo a delete');
  perform public.hub_remove('00000000-0000-4000-8000-00000000000b',true);
  perform pg_temp.be('b'); perform pg_temp.no('select public.hub_load()','not_a_member'); perform pg_temp.no(format('select public.hub_join(%L,''B'',true)',inv),'removed');
end $$;
rollback;
\echo ALL RULES PASSED
