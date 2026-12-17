<!-- SPDX-License-Identifier: Apache-2.0 OR MIT -->

# Example GraphQL Feed

A made-up product feed served over GraphQL, as a network of merchants might offer one: a `POST` of a JSON body with a bearer token, products at `data.shoppingProducts.resultList`, and an offset and limit that live in the body's `variables`. The token is a secret setting, the company and publisher IDs are plain settings, and each fills a `{key}` slot inside a string of the body or a header. A GraphQL `errors` entry in a `200` answer is an error (`errorPath`), never an empty page. The offset advances by the page size and stops at `totalCount`.

Fields as a Google Merchant style feed names them. Each product's `id` is its merchant's own, so two merchants of the network may repeat one; `adId` names the merchant's catalog, and the item ID joins the two as `adId:id` (decision 1009). The `two-merchants` test case holds two merchants sharing an `id` and a record with no `adId`, which has no item ID and is skipped. `productLength` is mapped to the depth, which reads right for a sofa and a chair; check one product of a real feed, since a few makers put the longest side there. `isDeleted` marks a product the source dropped, and the host writes it as a delete. `salePrice`, `lastUpdated` and `expirationDate` are kept as evidence, not read as the price. `recorded/` holds the responses the repository's tests serve.

Everything in this folder is made up: the hosts are on `example.com`, the maker does not exist and nothing is a real merchant's. The pace, 1.6 requests a second, is 500 calls in 5 minutes, which a real source may ask for.
