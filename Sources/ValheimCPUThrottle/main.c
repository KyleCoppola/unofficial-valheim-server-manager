// Private leased helper: cap only the verified server process; always resume on exit.

#include <libproc.h>
#include <mach/mach_time.h>
#include <signal.h>
#include <stdlib.h>
#include <stdio.h>
#include <time.h>
#include <unistd.h>
#include <string.h>
#include <fcntl.h>
#include <errno.h>
static volatile sig_atomic_t done=0;
static void stop(int sig) { (void)sig; done = 1; }
static double now(void){struct timespec t;clock_gettime(CLOCK_MONOTONIC,&t);return t.tv_sec+t.tv_nsec/1e9;}
int main(int argc,char **argv){
 if(argc!=4)return 2;
 pid_t pid=atoi(argv[1]),parent=getppid();double rate=atof(argv[3])/100.;
 if(pid<=1||rate!=0.05)return 2;
 fcntl(STDIN_FILENO,F_SETFL,O_NONBLOCK);
 char path[PROC_PIDPATHINFO_MAXSIZE],actual[4096],expected[4096];
 if(proc_pidpath(pid,path,sizeof(path))<=0||!realpath(path,actual)||!realpath(argv[2],expected)||strcmp(actual,expected))return 3;
 struct rusage_info_v4 info={0};
 if(proc_pid_rusage(pid,RUSAGE_INFO_V4,(rusage_info_t*)&info))return 4;
 uint64_t started=info.ri_proc_start_abstime,previousCPU=info.ri_user_time+info.ri_system_time;
 mach_timebase_info_data_t tb;mach_timebase_info(&tb);
 double previous=now(),lease=previous+3,balance=.002;int paused=0;
 signal(SIGINT,stop);signal(SIGTERM,stop);signal(SIGUSR1,stop);signal(SIGHUP,stop);
 while(!done&&getppid()==parent&&now()<lease){
  if(proc_pid_rusage(pid,RUSAGE_INFO_V4,(rusage_info_t*)&info)||info.ri_proc_start_abstime!=started)break;
  char heartbeat[64];ssize_t count=read(STDIN_FILENO,heartbeat,sizeof(heartbeat));
  if(count>0)lease=now()+3;
  else if(count==0)break;
  else if(errno!=EAGAIN&&errno!=EWOULDBLOCK&&errno!=EINTR)break;
  double current=now();uint64_t cpu=info.ri_user_time+info.ri_system_time;
  balance+=(current-previous)*rate-(double)(cpu-previousCPU)*tb.numer/tb.denom/1e9;
  if(balance>.005)balance=.005;
  previous=current;previousCPU=cpu;
  if(balance<0&&!paused){if(kill(pid,SIGSTOP))break;paused=1;}
  else if(balance>=0&&paused){if(kill(pid,SIGCONT))break;paused=0;}
  struct timespec delay={0,2000000};nanosleep(&delay,NULL);
 }
 if(!proc_pid_rusage(pid,RUSAGE_INFO_V4,(rusage_info_t*)&info)&&info.ri_proc_start_abstime==started)kill(pid,SIGCONT);
 return 0;
}
