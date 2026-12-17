


down strea sysnc :

we can add a tag per table to track the cost of each table in the downstream sync. This way, we can attribute costs accurately across Glue, Firehose, EMR, and Athena. By using tagged workgroups and CUR joins, we can generate a comprehensive view of the expenses associated with each table, allowing for better budgeting and resource allocation. But how can make this a mandatory practice across all teams and projects? We can implement a policy that requires tagging for all new tables and enforce it through code reviews and automated checks in our CI/CD pipeline.  is that the right approach?


is that OpenLineage sort of format is in plan to check the end to end lineage of the data flow? 
 Ex: tracing bad gold layer number back to the source  

 having partitioning standard will helps on not to overwhelming the downstream systems with too many small files.  when can not control is there a way to observe this ?