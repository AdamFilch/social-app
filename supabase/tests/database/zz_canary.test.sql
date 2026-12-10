begin;
select plan(1);
select ok(false, 'canary: this assertion must fail');
select * from finish();
rollback;
