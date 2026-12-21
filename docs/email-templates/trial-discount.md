<!--
Loops transactional template → product.trial_discount_transactional_id
Subject: Your {DATA_VARIABLE:product_name} discount code
Data variables: discount_code, pricing_url, product_name, sender_email

Sent because the person typed their address in the app after the trial ended, so open with
the code they asked for. If you run seasonal offers, keep the line about a better price: a
person who opens this during a bigger sale should pay the lower one.
-->

# Here's your discount code

```
{DATA_VARIABLE:discount_code}
```

Type it at checkout and the discount comes off your **{DATA_VARIABLE:product_name}**
license. If the site is running a better offer the day you buy, use that one instead.

[See prices]({DATA_VARIABLE:pricing_url})

---

You got this because you asked for a discount in {DATA_VARIABLE:product_name}. It's the only
email you'll get about it.

Questions? Write to {DATA_VARIABLE:sender_email}.
