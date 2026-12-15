/*
    B320_Team_10_Views.sql
    Team 10: Easton Fries & Gwyneth Shockley
    Last updated: 12/12/2026

    Our views plus the functions they use. Run the create/populate script
    first, then this one. You can rerun it as much as you want since it
    drops everything at the top.

    A few things we had to decide:
      - The current semester comes from today's date so we don't have to
        change anything next semester.
      - Past 3 academic years is this academic year and the two before it.
        A new academic year starts in the fall.
      - Fall 2026 doesn't have grades yet so it's left out of the GPAs.
      


*/

SET NOCOUNT ON;
GO


-- drop the views first, then the functions

DROP VIEW IF EXISTS v0_Student_Semesters;
DROP VIEW IF EXISTS v1_Completion_Report;
DROP VIEW IF EXISTS v2a_Student_Progress_Report_GoodStanding;
DROP VIEW IF EXISTS v2b_Student_Progress_Report_AcademicProbation;
DROP VIEW IF EXISTS v3_Student_GPA_Report;
DROP VIEW IF EXISTS v4_Student_Academic_Probation_Report;
DROP VIEW IF EXISTS v5_Student_Repeating_Courses_Report;
DROP VIEW IF EXISTS v6_Course_Completion_Report;
DROP VIEW IF EXISTS v7_Course_GPA_Bottom_Report;
DROP VIEW IF EXISTS v8_Classroom_Usage_Report;
DROP VIEW IF EXISTS v9a_Instructor_Teaching_Load_Classes_Report;
DROP VIEW IF EXISTS v9b_Instructor_Teaching_Load_Students_Report;
DROP VIEW IF EXISTS v10_Name_Change_Report;
GO

DROP FUNCTION IF EXISTS dbo.fn_StudentSemesters;   -- this used to be a function, it's the v0 view now
DROP FUNCTION IF EXISTS dbo.fn_GPARange;
DROP FUNCTION IF EXISTS dbo.fn_LatestMajor;
DROP FUNCTION IF EXISTS dbo.fn_MajorInSemester;
DROP FUNCTION IF EXISTS dbo.fn_Classification;
DROP FUNCTION IF EXISTS dbo.fn_CreditsEarned;
DROP FUNCTION IF EXISTS dbo.fn_CumulativeGPA;
DROP FUNCTION IF EXISTS dbo.fn_TermGPA;
DROP FUNCTION IF EXISTS dbo.fn_PreviousSemester;
DROP FUNCTION IF EXISTS dbo.fn_CurrentSemester;
DROP FUNCTION IF EXISTS dbo.fn_AcademicYear;
DROP FUNCTION IF EXISTS dbo.fn_SemesterName;
GO


-- FUNCTIONS

-- turns a PeriodCode like 202408 into 'Fall 2024'
-- first 4 digits are the year, last 2 are the term. we got the endings from
-- the ACADEMIC_PERIOD column in the offerings data and lined them up with
-- ACADEMIC_PERIOD_DESC: 01 is spring, 05 is summer, 08 is fall
-- 41 is fall too, it's only used once for Fall 2013 (201341)
-- we checked all 40 codes in the data and they all matched
CREATE FUNCTION dbo.fn_SemesterName (@PeriodCode VARCHAR(6))
RETURNS VARCHAR(20)
AS
BEGIN
    RETURN CASE RIGHT(@PeriodCode, 2)
               WHEN '01' THEN 'Spring'
               WHEN '05' THEN 'Summer'
               WHEN '08' THEN 'Fall'
               WHEN '41' THEN 'Fall'      -- only used for Fall 2013 (201341)
           END + ' ' + LEFT(@PeriodCode, 4);
END;
GO

-- which school year a semester belongs to
-- the school year starts in the fall, so Spring 2026 and Summer 2026 are
-- still part of the 2025 year. fall keeps its year, everything else is year - 1
-- v8, v9a, v9b and v10 use this for the "past 3 academic years" part
CREATE FUNCTION dbo.fn_AcademicYear (@PeriodCode VARCHAR(6))
RETURNS INT
AS
BEGIN
    RETURN CASE WHEN RIGHT(@PeriodCode, 2) IN ('08', '41')
                THEN CAST(LEFT(@PeriodCode, 4) AS INT)
                ELSE CAST(LEFT(@PeriodCode, 4) AS INT) - 1
           END;
END;
GO

-- what semester it is right now
-- grabs the newest term that's already started. PeriodCodes go in order
-- since the year is first, so MAX gives us the latest one
-- this way we never have to type in the current semester
CREATE FUNCTION dbo.fn_CurrentSemester ()
RETURNS VARCHAR(6)
AS
BEGIN
    DECLARE @Current VARCHAR(6);

    SELECT @Current = MAX(PeriodCode)
    FROM Terms
    WHERE TermStartDate <= CAST(GETDATE() AS DATE);

    RETURN @Current;
END;
GO

-- the fall or spring semester before the one you give it
-- it finds the biggest PeriodCode that's still smaller than this one, and
-- skips summer (05) since probation goes fall to spring to fall
-- ex. Spring 2026 gives you Fall 2025, not Summer 2025
-- v4 calls this twice to go back two semesters
CREATE FUNCTION dbo.fn_PreviousSemester (@PeriodCode VARCHAR(6))
RETURNS VARCHAR(6)
AS
BEGIN
    DECLARE @Previous VARCHAR(6);

    SELECT @Previous = MAX(PeriodCode)
    FROM Terms
    WHERE PeriodCode < @PeriodCode
      AND RIGHT(PeriodCode, 2) <> '05';

    RETURN @Previous;
END;
GO

-- a student's GPA for one semester
-- it's weighted by credits, so an A in a 4 credit class counts more than an
-- A in a 1 credit class. NULLIF is there so we never divide by 0
-- classes with no grade yet get left out because of the regular JOIN on Grades
-- comes back NULL if they had no grades that semester
CREATE FUNCTION dbo.fn_TermGPA (@StudentID INT, @PeriodCode VARCHAR(6))
RETURNS DECIMAL(4,2)
AS
BEGIN
    DECLARE @GPA DECIMAL(4,2);

    SELECT @GPA = SUM(Grades.GradePoints * Enrollments.EnrollmentCredits) / NULLIF(SUM(Enrollments.EnrollmentCredits), 0)
    FROM Enrollments
    JOIN Grades ON Grades.GradeID = Enrollments.GradeID
    JOIN CourseOfferings ON CourseOfferings.CourseOfferingID = Enrollments.CourseOfferingID
    JOIN Terms ON Terms.TermID = CourseOfferings.TermID
    WHERE Enrollments.StudentID = @StudentID
      AND Terms.PeriodCode = @PeriodCode;

    RETURN @GPA;
END;
GO

-- overall GPA through a semester
-- same math as fn_TermGPA but it takes every semester up to this one (<=)
-- if they retook a class both grades count
CREATE FUNCTION dbo.fn_CumulativeGPA (@StudentID INT, @ThroughPeriod VARCHAR(6))
RETURNS DECIMAL(4,2)
AS
BEGIN
    DECLARE @GPA DECIMAL(4,2);

    SELECT @GPA = SUM(Grades.GradePoints * Enrollments.EnrollmentCredits) / NULLIF(SUM(Enrollments.EnrollmentCredits), 0)
    FROM Enrollments
    JOIN Grades 
        ON Grades.GradeID = Enrollments.GradeID
    JOIN CourseOfferings 
        ON CourseOfferings.CourseOfferingID = Enrollments.CourseOfferingID
    JOIN Terms 
        ON Terms.TermID = CourseOfferings.TermID
    WHERE Enrollments.StudentID = @StudentID
      AND Terms.PeriodCode <= @ThroughPeriod;

    RETURN @GPA;
END;
GO

-- how many credits they passed before a semester starts
-- we use < so it's what they had going into the semester
-- F's don't count since you don't get credit for failing
-- ISNULL makes a new student 0 instead of NULL
CREATE FUNCTION dbo.fn_CreditsEarned (@StudentID INT, @BeforePeriod VARCHAR(6))
RETURNS DECIMAL(6,1)
AS
BEGIN
    DECLARE @Credits DECIMAL(6,1);

    SELECT @Credits = ISNULL(SUM(Enrollments.EnrollmentCredits), 0)
    FROM Enrollments
    JOIN Grades 
        ON Grades.GradeID = Enrollments.GradeID
    JOIN CourseOfferings 
        ON CourseOfferings.CourseOfferingID = Enrollments.CourseOfferingID
    JOIN Terms 
        ON Terms.TermID = CourseOfferings.TermID
    WHERE Enrollments.StudentID = @StudentID
      AND Terms.PeriodCode < @BeforePeriod
      AND Grades.GradePoints > 0;

    RETURN @Credits;
END;
GO

-- what year a student is at the start of a semester (1st year, alumni, etc)
-- we figure this out instead of storing it since it changes every semester
-- CASE goes top to bottom and stops at the first one that's true, so we check
-- graduated and transferred/expelled before credits. that way someone who
-- graduated with 120 credits shows up as alumni and not 4th year
-- EXISTS just checks if there's at least one row that matches
-- 0 credits = incoming, under 30 = 1st year, under 60 = 2nd, under 90 = 3rd, 90+ = 4th
CREATE FUNCTION dbo.fn_Classification (@StudentID INT, @PeriodCode VARCHAR(6))
RETURNS VARCHAR(20)
AS
BEGIN
    DECLARE @Credits DECIMAL(6,1) = dbo.fn_CreditsEarned(@StudentID, @PeriodCode);

    RETURN CASE
        WHEN EXISTS (SELECT 1 FROM StudentStandings
                     JOIN Terms 
                        ON Terms.TermID = StudentStandings.TermID
                     WHERE StudentStandings.StudentID = @StudentID
                       AND StudentStandings.StandingType = 'Graduated'
                       AND Terms.PeriodCode < @PeriodCode) THEN 'Alumni'
        WHEN EXISTS (SELECT 1 FROM StudentStandings
                     JOIN Terms 
                        ON Terms.TermID = StudentStandings.TermID
                     WHERE StudentStandings.StudentID = @StudentID
                       AND StudentStandings.StandingType IN ('Transferred', 'Expelled')
                       AND Terms.PeriodCode < @PeriodCode) THEN 'Former Student'
        WHEN @Credits = 0  THEN 'Incoming Student'
        WHEN @Credits < 30 THEN '1st Year'
        WHEN @Credits < 60 THEN '2nd Year'
        WHEN @Credits < 90 THEN '3rd Year'
        ELSE '4th Year'
    END;
END;
GO

-- what someone's major was during a semester, works for people who switched
-- a major counts if it started by that semester and hasn't ended yet, or ended
-- after it. LEFT JOIN on the end term since current majors don't have one
-- NULL means no major (like the professors taking classes)
CREATE FUNCTION dbo.fn_MajorInSemester (@StudentID INT, @PeriodCode VARCHAR(6))
RETURNS VARCHAR(100)
AS
BEGIN
    DECLARE @Major VARCHAR(100);

    SELECT TOP 1 @Major = Majors.MajorDesc
    FROM StudentMajor
    JOIN Majors 
        ON Majors.MajorID = StudentMajor.MajorID
    JOIN Terms StartTerm 
        ON StartTerm.TermID = StudentMajor.TermStartID
    LEFT JOIN Terms EndTerm 
        ON EndTerm.TermID = StudentMajor.TermEndID
    WHERE StudentMajor.StudentID = @StudentID
      AND StartTerm.PeriodCode <= @PeriodCode
      AND (StudentMajor.TermEndID IS NULL OR EndTerm.PeriodCode >= @PeriodCode)
    ORDER BY StartTerm.PeriodCode DESC;

    RETURN @Major;
END;
GO

-- someone's most recent major (for alumni it's what they graduated in)
-- the ORDER BY puts their current major first, then the one that ended last,
-- and TOP 1 grabs it
CREATE FUNCTION dbo.fn_LatestMajor (@StudentID INT)
RETURNS VARCHAR(100)
AS
BEGIN
    DECLARE @Major VARCHAR(100);

    SELECT TOP 1 @Major = Majors.MajorDesc
    FROM StudentMajor
    JOIN Majors 
        ON Majors.MajorID = StudentMajor.MajorID
    LEFT JOIN Terms 
        ON Terms.TermID = StudentMajor.TermEndID
    WHERE StudentMajor.StudentID = @StudentID
    ORDER BY CASE WHEN StudentMajor.TermEndID IS NULL THEN 1 
        ELSE 0 
        END DESC,   
             Terms.PeriodCode DESC;                                      

    RETURN @Major;
END;
GO

-- turns a GPA into a letter range (A, B+, B, C+ ...) on the USC scale
-- the cutoffs are halfway between letters, like 3.75 is halfway between
-- B+ (3.5) and A (4.0), so you get whichever letter you're closer to
CREATE FUNCTION dbo.fn_GPARange (@GPA DECIMAL(4,2))
RETURNS VARCHAR(5)
AS
BEGIN
    RETURN CASE
        WHEN @GPA IS NULL THEN NULL
        WHEN @GPA >= 3.75 THEN 'A'
        WHEN @GPA >= 3.25 THEN 'B+'
        WHEN @GPA >= 2.75 THEN 'B'
        WHEN @GPA >= 2.25 THEN 'C+'
        WHEN @GPA >= 1.75 THEN 'C'
        WHEN @GPA >= 1.25 THEN 'D+'
        WHEN @GPA >= 0.75 THEN 'D'
        ELSE 'F'
    END;
END;
GO

-- VIEWS

-- v0: this isn't one of the required reports, it's a helper the other views use
--     one row for each student for each semester they took classes, with their
--     major, year and GPAs. the subquery groups enrollments so each student
--     only shows up once a semester. doing it here keeps v2a, v2b, v3 and v4 short
CREATE VIEW v0_Student_Semesters
AS
SELECT Students.StudentID,
       Persons.FirstName,
       Persons.LastName,
       SemesterTotals.PeriodCode,
       dbo.fn_SemesterName(SemesterTotals.PeriodCode) AS Semester,
       dbo.fn_MajorInSemester(Students.StudentID, SemesterTotals.PeriodCode) AS Major,
       dbo.fn_Classification(Students.StudentID, SemesterTotals.PeriodCode) AS Classification,
       SemesterTotals.CreditsTaken,
       dbo.fn_TermGPA(Students.StudentID, SemesterTotals.PeriodCode) AS SemesterGPA,
       dbo.fn_CumulativeGPA(Students.StudentID, SemesterTotals.PeriodCode) AS OverallGPA
FROM Students
JOIN Persons 
    ON Persons.PersonID = Students.PersonID
JOIN (SELECT Enrollments.StudentID, Terms.PeriodCode, SUM(Enrollments.EnrollmentCredits) AS CreditsTaken
      FROM Enrollments
      JOIN CourseOfferings 
        ON CourseOfferings.CourseOfferingID = Enrollments.CourseOfferingID
      JOIN Terms 
        ON Terms.TermID = CourseOfferings.TermID
      GROUP BY Enrollments.StudentID, Terms.PeriodCode) SemesterTotals
  ON SemesterTotals.StudentID = Students.StudentID;
GO

-- v1: CS students and alumni right now, by major and year
--     also shows what percent of the major each group is
--     we use their latest major so alumni show up under what they graduated in
CREATE VIEW v1_Completion_Report
AS
SELECT Major,
       Classification,
       COUNT(*) AS NumberOfStudents,
       -- the SUM(COUNT(*)) OVER part is just the total for that major
       CAST(100.0 * COUNT(*) / SUM(COUNT(*)) OVER (PARTITION BY Major) AS DECIMAL(5,1)) AS PctOfMajor
FROM (
    SELECT Students.StudentID,
           dbo.fn_LatestMajor(Students.StudentID) AS Major,
           dbo.fn_Classification(Students.StudentID, dbo.fn_CurrentSemester()) AS Classification
    FROM Students
) StudentList
WHERE Major IN ('CSCI', 'ISAT')
  AND Classification <> 'Former Student'          -- leave out transfers and expelled students
GROUP BY Major, Classification;
GO

-- v2a: CS students each semester with a semester GPA of 2.0 or better
--      COUNT(*) is everyone who had grades, and the CASE inside SUM only counts
--      the ones at 2.0 or higher, so we can get the percent in one GROUP BY
CREATE VIEW v2a_Student_Progress_Report_GoodStanding
AS
SELECT PeriodCode,
       Semester,
       Major,
       Classification,
       SUM(CASE WHEN SemesterGPA >= 2.0 THEN 1 ELSE 0 END) AS NumberOfStudents,
       COUNT(*) AS StudentsWithGrades,
       CAST(100.0 * SUM(CASE WHEN SemesterGPA >= 2.0 THEN 1 ELSE 0 END) / COUNT(*)
            AS DECIMAL(5,1)) AS PctOfGroup,
       CAST(AVG(CASE WHEN SemesterGPA >= 2.0 THEN SemesterGPA END)
            AS DECIMAL(4,2)) AS AvgSemesterGPA
FROM v0_Student_Semesters
WHERE Major IN ('CSCI', 'ISAT')
  AND SemesterGPA IS NOT NULL          -- skip semesters with no grades yet
  AND Classification NOT IN ('Alumni', 'Former Student')
GROUP BY PeriodCode, Semester, Major, Classification
HAVING SUM(CASE WHEN SemesterGPA >= 2.0 THEN 1 ELSE 0 END) > 0;
GO

-- v2b: same as v2a but for students under 2.0
--      both leave out alumni and former students since they're not current students
CREATE VIEW v2b_Student_Progress_Report_AcademicProbation
AS
SELECT PeriodCode,
       Semester,
       Major,
       Classification,
       SUM(CASE WHEN SemesterGPA < 2.0 THEN 1 ELSE 0 END) AS NumberOfStudents,
       COUNT(*) AS StudentsWithGrades,
       CAST(100.0 * SUM(CASE WHEN SemesterGPA < 2.0 THEN 1 ELSE 0 END) / COUNT(*)
            AS DECIMAL(5,1)) AS PctOfGroup,
       CAST(AVG(CASE WHEN SemesterGPA < 2.0 THEN SemesterGPA END)
            AS DECIMAL(4,2)) AS AvgSemesterGPA
FROM v0_Student_Semesters
WHERE Major IN ('CSCI', 'ISAT')
  AND SemesterGPA IS NOT NULL          -- skip semesters with no grades yet
  AND Classification NOT IN ('Alumni', 'Former Student')
GROUP BY PeriodCode, Semester, Major, Classification
HAVING SUM(CASE WHEN SemesterGPA < 2.0 THEN 1 ELSE 0 END) > 0;
GO

-- v3: current CS students each semester by overall GPA range (no alumni)
--     fn_GPARange gives everyone a letter and then we count them
--     SUM(COUNT(*)) OVER is the total for the group so we can get a percent
CREATE VIEW v3_Student_GPA_Report
AS
SELECT PeriodCode,
       Semester,
       Major,
       Classification,
       GPARange,
       COUNT(*) AS NumberOfStudents,
       CAST(100.0 * COUNT(*) / SUM(COUNT(*)) OVER (PARTITION BY PeriodCode, Major, Classification)
            AS DECIMAL(5,1)) AS PctOfGroup
FROM (
    SELECT *, dbo.fn_GPARange(OverallGPA) AS GPARange
    FROM v0_Student_Semesters
    WHERE Major IN ('CSCI', 'ISAT')
      AND OverallGPA IS NOT NULL
      AND Classification NOT IN ('Alumni', 'Former Student')
) RangeList
GROUP BY PeriodCode, Semester, Major, Classification, GPARange;
GO

-- v4: students who went on probation each semester
--     their overall GPA was under 2.0 after last semester, but it wasn't the
--     semester before that, so it's new. SemesterGPA is from the semester that
--     dropped them. ex. for Spring 2026 we look at Fall 2025 and Spring 2025
--     the IS NULL part is for first year students who didn't have a GPA yet
CREATE VIEW v4_Student_Academic_Probation_Report
AS
SELECT PeriodCode,
       Semester,
       FirstName,
       LastName,
       Major,
       Classification,
       dbo.fn_TermGPA(StudentID, PrevSemester) AS SemesterGPA,
       dbo.fn_CumulativeGPA(StudentID, PrevSemester) AS OverallGPA
FROM (
    SELECT *,
           dbo.fn_PreviousSemester(PeriodCode) AS PrevSemester,
           dbo.fn_PreviousSemester(dbo.fn_PreviousSemester(PeriodCode)) AS TwoSemestersBack
    FROM v0_Student_Semesters
    WHERE Major IN ('CSCI', 'ISAT')
) SemesterList
WHERE dbo.fn_CumulativeGPA(StudentID, PrevSemester) < 2.0
  AND (dbo.fn_CumulativeGPA(StudentID, TwoSemestersBack) >= 2.0
       OR dbo.fn_CumulativeGPA(StudentID, TwoSemestersBack) IS NULL);
GO

-- v5: students who took a course more than once
--     shows their first try and their latest one, and 'in progress' if they're
--     retaking it right now
--     ROW_NUMBER numbers each person's attempts at a course, once oldest first and
--     once newest first, so 1 is the first try and 1 the other way is the last try.
--     then we join Attempts to itself to get both on the same row
--     LEFT JOIN on Grades so a class with no grade yet still shows up
CREATE VIEW v5_Student_Repeating_Courses_Report
AS
WITH Attempts AS (
    SELECT Enrollments.StudentID,
           CourseOfferings.CourseID,
           Terms.PeriodCode,
           Grades.LetterGrade,
           Enrollments.GradeID,
           ROW_NUMBER() OVER (
                PARTITION BY Enrollments.StudentID, CourseOfferings.CourseID
                ORDER BY Terms.PeriodCode ASC, Enrollments.EnrollmentID ASC
            ) AS FirstToLast,

            ROW_NUMBER() OVER (
                PARTITION BY Enrollments.StudentID, CourseOfferings.CourseID
                ORDER BY Terms.PeriodCode DESC, Enrollments.EnrollmentID DESC
            ) AS LastToFirst,
           COUNT(*)     OVER (PARTITION BY Enrollments.StudentID, CourseOfferings.CourseID) AS TimesTaken
    FROM Enrollments
    JOIN CourseOfferings 
        ON CourseOfferings.CourseOfferingID = Enrollments.CourseOfferingID
    JOIN Terms 
        ON Terms.TermID = CourseOfferings.TermID
    LEFT JOIN Grades 
        ON Grades.GradeID = Enrollments.GradeID
)
SELECT Persons.FirstName,
       Persons.LastName,
       dbo.fn_LatestMajor(FirstTry.StudentID) AS Major,
       Subjects.SubjectCode + ' ' + Courses.CourseNumber AS Course,
       Courses.CourseTitle,
       FirstTry.TimesTaken,
       dbo.fn_SemesterName(FirstTry.PeriodCode) AS FirstAttemptSemester,
       FirstTry.LetterGrade AS FirstAttemptGrade,
       dbo.fn_SemesterName(LastTry.PeriodCode) AS FinalAttemptSemester,
       CASE WHEN LastTry.GradeID IS NULL THEN 'in progress' ELSE LastTry.LetterGrade END AS FinalAttemptGrade
FROM Attempts FirstTry
JOIN Attempts LastTry 
    ON LastTry.StudentID = FirstTry.StudentID AND LastTry.CourseID = FirstTry.CourseID AND LastTry.LastToFirst = 1
JOIN Students 
    ON Students.StudentID = FirstTry.StudentID
JOIN Persons 
    ON Persons.PersonID = Students.PersonID
JOIN Courses 
    ON Courses.CourseID = FirstTry.CourseID
JOIN Subjects 
    ON Subjects.SubjectID = Courses.SubjectID
WHERE FirstTry.FirstToLast = 1
  AND FirstTry.TimesTaken > 1;
GO

-- v6: every class Math & Comp Sci offered each semester, with how many CS students
--     got a C or better and how many didn't. we find the department through the
--     CSCI subject so we don't have to type in an ID
--     it's done in 3 steps in the WITH part:
--       CourseStudentResults - each student gets a 1 or 0 for graded and passed,
--         so someone in two sections of the same class counts once
--       CourseTotals - adds those up for each course
--       CourseSections - every course offered, so ones with no CS students still show up
--     the CASE in the percents keeps it from dividing by 0
CREATE VIEW v6_Course_Completion_Report
AS
WITH CourseStudentResults AS (
    
    SELECT Terms.PeriodCode,
           CourseOfferings.CourseID,
           Enrollments.StudentID,
           MAX(CASE
                   WHEN Grades.GradeID IS NOT NULL THEN 1
                   ELSE 0
               END) AS HasGrade,
           MAX(CASE
                   WHEN Grades.GradePoints >= 2.0 THEN 1
                   ELSE 0
               END) AS PassedCOrBetter
    FROM Enrollments
    JOIN CourseOfferings 
        ON CourseOfferings.CourseOfferingID = Enrollments.CourseOfferingID
    JOIN Terms 
        ON Terms.TermID = CourseOfferings.TermID
    LEFT JOIN Grades 
        ON Grades.GradeID = Enrollments.GradeID
    WHERE dbo.fn_MajorInSemester(Enrollments.StudentID, Terms.PeriodCode) IN ('CSCI', 'ISAT')
    GROUP BY Terms.PeriodCode, CourseOfferings.CourseID, Enrollments.StudentID
),
CourseTotals AS (
    
    SELECT PeriodCode,
           CourseID,
           SUM(HasGrade) AS CSStudentsGraded,
           SUM(PassedCOrBetter) AS PassedCOrBetter,
           SUM(CASE
                   WHEN HasGrade = 1 AND PassedCOrBetter = 0 THEN 1
                   ELSE 0
               END) AS NotPassed
    FROM CourseStudentResults
    GROUP BY PeriodCode, CourseID
),
CourseSections AS (
    SELECT CourseOfferings.CourseID,
           Terms.PeriodCode,
           COUNT(DISTINCT CourseOfferings.CourseOfferingID) AS Sections
    FROM CourseOfferings
    JOIN Terms ON Terms.TermID = CourseOfferings.TermID
    GROUP BY CourseOfferings.CourseID, Terms.PeriodCode
)
SELECT CourseSections.PeriodCode,
       dbo.fn_SemesterName(CourseSections.PeriodCode) AS Semester,
       Subjects.SubjectCode + ' ' + Courses.CourseNumber AS Course,
       Courses.CourseTitle,
       CourseSections.Sections,
       ISNULL(CourseTotals.CSStudentsGraded, 0) AS CSStudentsGraded,
       ISNULL(CourseTotals.PassedCOrBetter, 0) AS PassedCOrBetter,

       CAST(
           CASE
               WHEN ISNULL(CourseTotals.CSStudentsGraded, 0) = 0 THEN 0
               ELSE 100.0 * CourseTotals.PassedCOrBetter / CourseTotals.CSStudentsGraded
           END AS DECIMAL(5,1)
       ) AS PctPassed,

       ISNULL(CourseTotals.NotPassed, 0) AS NotPassed,

       CAST(
           CASE
               WHEN ISNULL(CourseTotals.CSStudentsGraded, 0) = 0 THEN 0
               ELSE 100.0 * CourseTotals.NotPassed / CourseTotals.CSStudentsGraded
           END AS DECIMAL(5,1)
       ) AS PctNotPassed

FROM CourseSections
JOIN Courses 
    ON Courses.CourseID = CourseSections.CourseID
JOIN Subjects 
    ON Subjects.SubjectID = Courses.SubjectID
LEFT JOIN CourseTotals
    ON CourseTotals.CourseID = CourseSections.CourseID
      AND CourseTotals.PeriodCode = CourseSections.PeriodCode

WHERE Subjects.DepartmentID = (
    SELECT DepartmentID
    FROM Subjects
    WHERE SubjectCode = 'CSCI'
);
GO

-- v7: the 5 CSCI courses with the lowest average grade, out of every grade
--     ever given in them. the requirement says Computer Science, so we only
--     looked at CSCI courses within the department
--     views can only have ORDER BY when they use TOP, which is why this one can
CREATE VIEW v7_Course_GPA_Bottom_Report
AS
SELECT TOP 5
       Subjects.SubjectCode + ' ' + Courses.CourseNumber AS Course,
       Courses.CourseTitle,
       COUNT(*) AS GradesGiven,
       CAST(AVG(Grades.GradePoints) AS DECIMAL(4,2)) AS AvgGPA,
       SUM(CASE
               WHEN Grades.GradePoints < 2.0 THEN 1
               ELSE 0
           END) AS BelowC

FROM Enrollments
JOIN Grades 
    ON Grades.GradeID = Enrollments.GradeID
JOIN CourseOfferings 
    ON CourseOfferings.CourseOfferingID = Enrollments.CourseOfferingID
JOIN Courses 
    ON Courses.CourseID = CourseOfferings.CourseID
JOIN Subjects 
    ON Subjects.SubjectID = Courses.SubjectID

WHERE Subjects.SubjectCode = 'CSCI'

GROUP BY Subjects.SubjectCode, Courses.CourseNumber, Courses.CourseTitle

ORDER BY AVG(Grades.GradePoints) ASC, COUNT(*) DESC;
GO

-- v8: how many classes met in each room each semester, past 3 academic years
--     the WEB buildings are left out since online classes don't use a room
--     CROSS JOIN gives every room with every semester, then the LEFT JOIN adds
--     the classes that actually met there. ISNULL makes the empty ones 0 since
--     the requirement doesn't want NULL. the SUM OVER is each room's 3 year total
CREATE VIEW v8_Classroom_Usage_Report
AS
WITH Semesters AS (
    SELECT DISTINCT PeriodCode
    FROM Terms
    WHERE dbo.fn_AcademicYear(PeriodCode) >= dbo.fn_AcademicYear(dbo.fn_CurrentSemester()) - 2
      AND PeriodCode <= dbo.fn_CurrentSemester()
),
RoomUse AS (
    SELECT Meetings.LocationID, Terms.PeriodCode, COUNT(DISTINCT Meetings.CourseOfferingID) AS Classes
    FROM Meetings
    JOIN CourseOfferings 
        ON CourseOfferings.CourseOfferingID = Meetings.CourseOfferingID
    JOIN Terms 
        ON Terms.TermID = CourseOfferings.TermID
    WHERE Meetings.MeetingDesc = 'Class'
    GROUP BY Meetings.LocationID, Terms.PeriodCode
)
SELECT Locations.BuildingName,
       Locations.RoomNumber,
       Semesters.PeriodCode,
       dbo.fn_SemesterName(Semesters.PeriodCode) AS Semester,
       ISNULL(RoomUse.Classes, 0) AS ClassesTaught,
       SUM(ISNULL(RoomUse.Classes, 0)) OVER (PARTITION BY Locations.LocationID) AS TotalPast3Years
FROM Locations
CROSS JOIN Semesters
LEFT JOIN RoomUse 
    ON RoomUse.LocationID = Locations.LocationID AND RoomUse.PeriodCode = Semesters.PeriodCode
WHERE Locations.BuildingName NOT IN ('WEB', 'WEB2', '2WEB')
  AND Locations.RoomNumber IS NOT NULL;
GO

-- v9a: how many CSCI, ISAT and MATH classes each instructor taught each semester,
--      past 3 academic years. same idea as v8, every instructor gets every semester,
--      0 if they didn't teach, and a total at the end
CREATE VIEW v9a_Instructor_Teaching_Load_Classes_Report
AS
WITH Semesters AS (
    SELECT DISTINCT PeriodCode
    FROM Terms
    WHERE dbo.fn_AcademicYear(PeriodCode) >= dbo.fn_AcademicYear(dbo.fn_CurrentSemester()) - 2
      AND PeriodCode <= dbo.fn_CurrentSemester()
),
Teaching AS (
    SELECT OfferingInstructors.PersonID, Terms.PeriodCode, COUNT(DISTINCT CourseOfferings.CourseOfferingID) AS Classes
    FROM OfferingInstructors
    JOIN CourseOfferings 
        ON CourseOfferings.CourseOfferingID = OfferingInstructors.CourseOfferingID
    JOIN Courses 
        ON Courses.CourseID = CourseOfferings.CourseID
    JOIN Subjects 
        ON Subjects.SubjectID = Courses.SubjectID
    JOIN Terms 
        ON Terms.TermID = CourseOfferings.TermID
    WHERE Subjects.SubjectCode IN ('CSCI', 'ISAT', 'MATH')
      AND Terms.PeriodCode IN (SELECT PeriodCode FROM Semesters)
    GROUP BY OfferingInstructors.PersonID, Terms.PeriodCode
),
TeacherList AS (
    SELECT DISTINCT PersonID FROM Teaching
)
SELECT Persons.LastName,
       Persons.FirstName,
       Semesters.PeriodCode,
       dbo.fn_SemesterName(Semesters.PeriodCode) AS Semester,
       ISNULL(Teaching.Classes, 0) AS ClassesTaught,
       SUM(ISNULL(Teaching.Classes, 0)) OVER (PARTITION BY TeacherList.PersonID) AS TotalClasses
FROM TeacherList
JOIN Persons 
    ON Persons.PersonID = TeacherList.PersonID
CROSS JOIN Semesters
LEFT JOIN Teaching 
    ON Teaching.PersonID = TeacherList.PersonID AND Teaching.PeriodCode = Semesters.PeriodCode;
GO

-- v9b: how many students each CSCI, ISAT and MATH instructor had each semester,
--      past 3 academic years, with a total. the requirements called this one v9a
--      too so we went with v9b. COUNT(DISTINCT) means a student in two of the same
--      teacher's classes only counts once
CREATE VIEW v9b_Instructor_Teaching_Load_Students_Report
AS
WITH Semesters AS (
    SELECT DISTINCT PeriodCode
    FROM Terms
    WHERE dbo.fn_AcademicYear(PeriodCode) >= dbo.fn_AcademicYear(dbo.fn_CurrentSemester()) - 2
      AND PeriodCode <= dbo.fn_CurrentSemester()
),
Taught AS (
    SELECT OfferingInstructors.PersonID, Terms.PeriodCode, COUNT(DISTINCT Enrollments.StudentID) AS Students
    FROM OfferingInstructors
    JOIN CourseOfferings 
        ON CourseOfferings.CourseOfferingID = OfferingInstructors.CourseOfferingID
    JOIN Courses 
        ON Courses.CourseID = CourseOfferings.CourseID
    JOIN Subjects 
        ON Subjects.SubjectID = Courses.SubjectID
    JOIN Terms 
        ON Terms.TermID = CourseOfferings.TermID
    LEFT JOIN Enrollments 
        ON Enrollments.CourseOfferingID = CourseOfferings.CourseOfferingID
    WHERE Subjects.SubjectCode IN ('CSCI', 'ISAT', 'MATH')
      AND Terms.PeriodCode IN (SELECT PeriodCode FROM Semesters)
    GROUP BY OfferingInstructors.PersonID, Terms.PeriodCode
),
TeacherList AS (
    SELECT DISTINCT PersonID FROM Taught
)
SELECT Persons.LastName,
       Persons.FirstName,
       Semesters.PeriodCode,
       dbo.fn_SemesterName(Semesters.PeriodCode) AS Semester,
       ISNULL(Taught.Students, 0) AS StudentsTaught,
       SUM(ISNULL(Taught.Students, 0)) OVER (PARTITION BY TeacherList.PersonID) AS TotalStudents
FROM TeacherList
JOIN Persons 
    ON Persons.PersonID = TeacherList.PersonID
CROSS JOIN Semesters
LEFT JOIN Taught 
    ON Taught.PersonID = TeacherList.PersonID AND Taught.PeriodCode = Semesters.PeriodCode;
GO

-- v10: everyone who changed their name in the past 3 academic years
--      shows the new name, the old name, about when it changed, and if they're a
--      student, a professor or both. the old names come from PersonNameHistory,
--      which the trigger fills in. since everyone is in Persons, one person can be both
CREATE VIEW v10_Name_Change_Report
AS
SELECT Persons.FirstName AS CurrentFirstName,
       Persons.LastName AS CurrentLastName,
       PersonNameHistory.FirstName AS PriorFirstName,
       PersonNameHistory.LastName AS PriorLastName,
       dbo.fn_SemesterName(Terms.PeriodCode) AS ChangedAround,
       CASE
           WHEN EXISTS (SELECT 1 FROM Students WHERE Students.PersonID = Persons.PersonID)
            AND EXISTS (SELECT 1 FROM OfferingInstructors WHERE OfferingInstructors.PersonID = Persons.PersonID) THEN 'Both'
           WHEN EXISTS (SELECT 1 FROM Students WHERE Students.PersonID = Persons.PersonID) THEN 'Student'
           WHEN EXISTS (SELECT 1 FROM OfferingInstructors WHERE OfferingInstructors.PersonID = Persons.PersonID) THEN 'Professor'
           ELSE 'Other'
       END AS Role
FROM PersonNameHistory
JOIN Persons 
    ON Persons.PersonID = PersonNameHistory.PersonID
JOIN Terms 
    ON Terms.TermID = PersonNameHistory.ChangedTermID
WHERE dbo.fn_AcademicYear(Terms.PeriodCode) >= dbo.fn_AcademicYear(dbo.fn_CurrentSemester()) - 2;
GO


/* ---------------------------------------------------------------------------


-- v1: how many CS students and alumni there are right now, by major and year
SELECT 'v1 Completion' AS Report, *
FROM v1_Completion_Report
ORDER BY Major, CASE Classification            -- year order instead of A-Z
             WHEN 'Incoming Student' THEN 0
             WHEN '1st Year' THEN 1
             WHEN '2nd Year' THEN 2
             WHEN '3rd Year' THEN 3
             WHEN '4th Year' THEN 4
             ELSE 5                          -- alumni last
         END;

-- v2a: CS students with a semester GPA of 2.0 or better, each semester
SELECT 'v2a Good Standing' AS Report, *
FROM v2a_Student_Progress_Report_GoodStanding
ORDER BY PeriodCode, Major, CASE Classification            -- year order instead of A-Z
             WHEN 'Incoming Student' THEN 0
             WHEN '1st Year' THEN 1
             WHEN '2nd Year' THEN 2
             WHEN '3rd Year' THEN 3
             WHEN '4th Year' THEN 4
             ELSE 5                          -- alumni last
         END;

-- v2a, BUT only last semester (the most recent one with grades)
SELECT 'v2a Good Standing - last semester' AS Report, *
FROM v2a_Student_Progress_Report_GoodStanding
WHERE PeriodCode = dbo.fn_PreviousSemester(dbo.fn_CurrentSemester())
ORDER BY Major, CASE Classification            -- year order instead of A-Z
             WHEN 'Incoming Student' THEN 0
             WHEN '1st Year' THEN 1
             WHEN '2nd Year' THEN 2
             WHEN '3rd Year' THEN 3
             WHEN '4th Year' THEN 4
             ELSE 5                          -- alumni last
         END;

-- v2b: CS students with a semester GPA under 2.0, each semester
SELECT 'v2b Academic Probation' AS Report, *
FROM v2b_Student_Progress_Report_AcademicProbation
ORDER BY PeriodCode, Major, CASE Classification            -- year order instead of A-Z
             WHEN 'Incoming Student' THEN 0
             WHEN '1st Year' THEN 1
             WHEN '2nd Year' THEN 2
             WHEN '3rd Year' THEN 3
             WHEN '4th Year' THEN 4
             ELSE 5                          -- alumni last
         END;

-- v3: current CS students by overall GPA range (no alumni), this semester
SELECT 'v3 GPA Ranges' AS Report, *
FROM v3_Student_GPA_Report
WHERE PeriodCode = dbo.fn_CurrentSemester()
ORDER BY Major, CASE Classification            -- year order instead of A-Z
             WHEN 'Incoming Student' THEN 0
             WHEN '1st Year' THEN 1
             WHEN '2nd Year' THEN 2
             WHEN '3rd Year' THEN 3
             WHEN '4th Year' THEN 4
             ELSE 5                          -- alumni last
         END, GPARange;

-- v4: students who went on academic probation, by semester
SELECT 'v4 New Probation' AS Report, *
FROM v4_Student_Academic_Probation_Report
ORDER BY PeriodCode, LastName;

-- v5: students who have repeated a course or are repeating one now
SELECT 'v5 Repeating Courses' AS Report, *
FROM v5_Student_Repeating_Courses_Report
ORDER BY LastName, Course;

-- v6: Math & Comp Sci classes with how many CS students passed with a C or better
SELECT 'v6 Course Completion' AS Report, *
FROM v6_Course_Completion_Report
WHERE CSStudentsGraded > 0
ORDER BY PeriodCode, Course;

-- v7: the 5 CSCI courses with the lowest average GPA
SELECT 'v7 Lowest GPA Courses' AS Report, *
FROM v7_Course_GPA_Bottom_Report
ORDER BY AvgGPA;

-- v8: classes taught in each classroom by semester, past 3 academic years
SELECT 'v8 Classroom Usage' AS Report, *
FROM v8_Classroom_Usage_Report
ORDER BY TotalPast3Years DESC, BuildingName, RoomNumber, PeriodCode;

-- v9a: CSCI/ISAT/MATH classes each instructor taught by semester, past 3 years
SELECT 'v9a Teaching Load - Classes' AS Report, *
FROM v9a_Instructor_Teaching_Load_Classes_Report
ORDER BY TotalClasses DESC, LastName, PeriodCode;

-- v9b: students each CSCI/ISAT/MATH instructor taught by semester, past 3 years
SELECT 'v9b Teaching Load - Students' AS Report, *
FROM v9b_Instructor_Teaching_Load_Students_Report
ORDER BY TotalStudents DESC, LastName, PeriodCode;

-- v10: people who changed their name in the past 3 academic years
SELECT 'v10 Name Changes' AS Report, *
FROM v10_Name_Change_Report;

--------------------------------------------------------------------------- */
