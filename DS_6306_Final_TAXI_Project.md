**DS 6306 Final Project**

**Predicting NYC Yellow Taxi Tips**

> In this project, you will study tipping behavior in New York City
> Yellow Taxis. Your goals are twofold: first, to build a model that
> predicts the tip amount, and second, to develop meaningful insights
> into when, why, and how much people tip. This project is about both
> prediction and insight.
>
> A strong project does not need to use all of the available taxi data.
> In fact, some of the best projects may come from a smaller, more
> focused subset of the data if that subset allows you to produce useful
> insights and a strong prediction model. There is no minimum sample
> size requirement for this project. You will not be graded on how much
> data you use. You will be graded on the usefulness and quality of your
> insights, the thoroughness of your analysis and inference, and the
> quality of your prediction model.

**Project Theme**

> The main question for this project is:
>
> Can we predict how much a rider will tip, and what can we learn about
> tipping behavior in NYC Yellow Taxis?
>
> You should approach this project from both a prediction perspective
> and an insight / inference perspective.

**Initial Directions**

> A. Locate the data: [[TLC Trip Record
> Data]{.underline}](https://www.nyc.gov/site/tlc/about/tlc-trip-record-data.page)
>
> B. Pick a year: Choose one full calendar year of NYC Yellow Taxi data.
>
> C. Study only *[Yellow Taxis]{.underline}* in NYC:
>
> D. Import the PARQUET files using the arrow package.
>
> The taxi trip files are stored in PARQUET format. PARQUET is a
> compressed, column-based file format that is useful for large datasets
> because it stores data efficiently and can be read quickly. Use the
> following code to import a PARQUET file into R:
>
> install.packages("arrow")\
> library(arrow)\
> library(dplyr)\
> \
> taxi \<- read_parquet(file.choose(), header = TRUE)\
> head(taxi)

**Important Scope Note**

> You are not expected to use all of the data. There is no sample size
> requirement. The key is not the quantity of data used, but the quality
> of the questions asked, the analysis performed, the insights
> developed, and the predictive results obtained.
>
> A project based on a relatively small subset of the data (ie. One or
> two zones) can still be excellent if it produces:

-   useful and interesting insights

-   careful and thoughtful analysis

-   and a strong prediction model

**The Grade Depends On:**

> 1\. Insights on Tipping
>
> Quality and usefulness of the insight:
>
> You must produce at least 2 insights related to tipping behavior.
>
> These insights may focus on a subset of the data (like a single
> traffic zone or comparing two or more traffic zones).
>
> Your insights should go beyond simple description. They should help
> explain something meaningful about tipping behavior, such as:

-   when tips tend to be higher or lower

-   where tips differ across zones

-   whether trip characteristics relate to tipping and if those
    > relationships depend on other parts of the data

-   whether payment or fare patterns are associated with different tip
    > levels

> Thoroughness of analysis and inference:
>
> You should support your insights with careful analysis, appropriate
> visualizations, and thoughtful interpretation. Strong projects will
> not just describe a pattern, but will also explain why the pattern
> matters and what it may mean.
>
> 2\. Prediction Model
>
> You must build a linear regression model that predicts tip amount.
>
> Your prediction model must achieve at least:
>
> RMSE ≤ 2 and MAE ≤ 1.5
>
> Make sure and address the assumptions of the model, any outliers that
> may be present, any feature engineering that was conducted and how the
> variables were selected (may be included in the EDA.)
>
> Methods: You are limited to the methods we studied in this course.
>
> 3\. RShiny App with Natural Language Interaction
>
> You must build an RShiny dashboard that allows a user to interact with
> your project results. The app should communicate the key findings of
> your analysis and include an interactive natural language feature
> powered by either:

-   RAG (Retrieval -- Augmented Generation)

-   a fine-tuned language model, or

-   a combination of both.

-   Report two or more evaluation statistics / metrics to evaluate your
    > RAG application.

> The purpose of this feature is to allow a user to ask questions about
> the project in plain English and receive useful answers grounded in
> your analysis, model, or supporting project materials.
>
> Examples of acceptable natural language features include:

-   asking questions about tipping patterns discovered in your analysis

-   asking for interpretation of model results

-   asking about differences across zones, times, or trip conditions

-   asking for summaries of findings shown in the dashboard

-   asking questions answered from a project knowledge base, report, or
    > prepared analysis documents

> Your app should do more than simply display static graphs. It should
> provide a meaningful interactive experience that helps a user explore
> your results.
>
> A strong app will include:

-   clear and professional dashboard design

-   interactive visualizations or controls

-   a useful natural language question-answering feature

-   responses that are grounded in your project and not purely generic

> To be clear, this is a proof of concept. Your RAG / Fine Tuned feature
> does not need to be able to address every question that is posed to
> it. It should however be able to answer a few basic ones.

**Deliverables**

> 1\. Code
>
> Submit organized and commented code for:

-   reading the PARQUET data

-   cleaning and preparing the data

-   analysis and visualization

-   modeling and evaluation

> 2\. Presentation Deck
>
> 3\. Final video presentation
>
> Submit an 8-minute video presenting your project.
>
> Both group members must appear in the presentation, and each student
> should speak for approximately 3 to 3.5 minutes.
>
> Each group will receive:

-   the same analysis grade

-   different presentation grades for each student

> Both students are expected to understand and check the entire
> analysis, not just the part they personally worked on. If there is an
> error, misinterpretation, or incorrect statement anywhere in the
> project or presentation, both partners will receive the same deduction
> on the analysis portion.
>
> One advantage of a recorded presentation is that it can be reviewed
> before submission. If something is not said correctly, you should redo
> or rerecord that portion before turning it in.
>
> 4\. RShiny App
>
> Submit an RShiny app that includes:

-   visual presentation of your analysis and/or model results

-   interactivity through filters, selections, or user controls

-   a natural language interface using RAG, fine-tuning, or both

**Suggested Starting Point**

> A strong way to begin would be:

1.  Pick a year of Yellow Taxi data.

2.  Import the PARQUET files into R using arrow.

3.  Decide what subset of the data you want to study, if any.

4.  Define and clean the tip-related variables.

5.  Explore the data to identify possible tipping patterns.

6.  Develop 3 useful insights.

7.  Build a prediction model for tip amount.

8.  Check whether your model meets the RMSE and MAE thresholds.

9.  Present both your findings and your model clearly.

10. Build an **RShiny dashboard** to communicate your findings.

11. Add a natural language feature using RAG, fine-tuning, or both so
    > users can ask questions about the project.

12. Test the app to make sure the responses are useful and connected to
    > your actual analysis.
