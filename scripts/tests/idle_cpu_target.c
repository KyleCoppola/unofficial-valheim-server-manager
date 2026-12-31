#include <libproc.h>
#include <mach/mach_time.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>
#include <string.h>
static volatile sig_atomic_t done=0;
static void stop(int sig) { (void)sig; done = 1; }
static double now(void){struct timespec t;clock_gettime(CLOCK_MONOTONIC,&t);return t.tv_sec+t.tv_nsec/1e9;}
int main(int argc,char **argv){
 if(argc==3&&!strcmp(argv[1],"stat")){
  struct rusage_info_v4 info={0};mach_timebase_info_data_t tb;mach_timebase_info(&tb);
  if(proc_pid_rusage(atoi(argv[2]),RUSAGE_INFO_V4,(rusage_info_t*)&info))return 1;
  printf("%.9f\n",(double)(info.ri_user_time+info.ri_system_time)*tb.numer/tb.denom/1e9);return 0;
 }
 signal(SIGTERM,stop);signal(SIGINT,stop);
 volatile unsigned long value=0;double end=now()+120;
 while(!done&&now()<end){for(int i=0;i<10000;i++)value+=i;}
 return 0;
}
