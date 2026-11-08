# Best time to buy and sell a stock


# Given prices, where prices[i] is the stock price on day i, 
# return the maximum profit from buying once and selling later. Return 0 if no profit is possible.

# What exactly am I trying to calculate?
# I am looking to calculate the greatest positive difference between a buying and selling opportunity

# What information do I need in order to calculate it?

# buying opportunuty (x) and selling opportunity (y) were index of x - y, 
# y - x difference yields the greatest positive difference
# We want x to come first compared to y to yield the highest + result

# What information do I need to retain as I process the input?”
# min and max_profit up until the point

# min = 7 i 
# max = 4 i + 1

# result = 

# 



# day 1     day 2   day 3       day 4       day 5
# 7           4        2        1            8

# 




# You're given a sorted array of integers and a target. Return the indices of two numbers that sum to the target.

# 1 2 3 4 6 10
# Target is 10

# Indices at 0 and 5 is what I must return

# What exactly am I trying to calculate? 
# I am returning two indices that sum to the target

# What information do I need in order to calculate it?
# I must know what pair of integers will ideally equal our target value
# Must keep track of integer pairs and the answer it equates to

# What information do I need to retain as I process the input?”
# current sum Less than or equal or greater than current target


# 1 + 6 -> 7 < 10
# 2 + 6 -> 8 < 10
# 3 + 6 -> 9 < 10
# 4 + 6 -> 10 == 10

# 1 + 10 = 11 > 10

# 
 