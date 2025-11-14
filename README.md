# GELU bf16近似计算实现

1.pipeline： MUL1.702->负数 -> exp -> add\_1 -> 倒数 ->乘法  
2.latency = 28
3.time： 3ns aclk ： WNS 0.763ns  
4.ParallelNum = 16


11.14

1\.所有block文件引出ParallelNum 参数作为流水线并行度的调控

2.tb文件测试更改ParallelNum，仿真结果也通过

3\.乘法ip名字为bf16\_mul, 其中位宽在block design中调，latency = 4 ， max usage，bf16 的乘法模块





